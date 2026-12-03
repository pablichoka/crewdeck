//! Servidor MCP por stdio (`crewdeck mcp`). JSON-RPC 2.0 delimitado por líneas, sin
//! dependencias nuevas. Versiones de protocolo: ver [`SUPPORTED_VERSIONS`] y docs/mcp.md.
//!
//! Reparto de hilos: el principal lee stdin y atiende lo barato (`initialize`, `ping`,
//! `tools/list`, cancelaciones); las `tools/call` pasan a un único hilo de trabajo, así que se
//! ejecutan de una en una y un `ping` o una cancelación nunca esperan a un `mo` lento. En stdout
//! solo se escribe JSON-RPC (una línea por mensaje); todo lo demás va a stderr.

pub mod apply;
pub mod args;
pub mod limit;
pub mod safety;
pub mod tools;

use crate::backend::mole;
use crate::config::Config;
use crate::contract::Envelope;
use crate::error::Error;
use serde_json::{json, Value};
use std::io::{BufRead, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tools::Tools;

/// De la más reciente a la más antigua. La más reciente es la de la especificación vigente
/// (modelcontextprotocol.io, 2025-11-25). Solo versiones sin lotes JSON-RPC: 2025-03-26 y
/// 2024-11-05 los admiten y este servidor no, así que no se anuncian.
pub const SUPPORTED_VERSIONS: [&str; 2] = ["2025-11-25", "2025-06-18"];
/// Una petición más larga se rechaza sin leerla entera en memoria.
pub const MAX_REQUEST_BYTES: usize = 1024 * 1024;
/// Al cerrarse stdin, tiempo que se da a una llamada en curso antes de cancelarla.
const EOF_GRACE: Duration = Duration::from_secs(2);
const MAX_CANCELLED_IDS: usize = 256;

// Códigos JSON-RPC 2.0.
const PARSE_ERROR: i64 = -32700;
const INVALID_REQUEST: i64 = -32600;
const METHOD_NOT_FOUND: i64 = -32601;
const INVALID_PARAMS: i64 = -32602;

#[derive(Default)]
struct State {
    inflight: Option<Value>,
    /// Ids de `tools/call` recibidas y aún no arrancadas.
    queued: Vec<Value>,
    cancelled: Vec<Value>,
}

struct Shared<W> {
    out: Mutex<W>,
    tools: Tools,
    state: Mutex<State>,
    closing: AtomicBool,
}

struct Job {
    id: Value,
    name: String,
    args: Value,
}

enum Line {
    Eof,
    Text(Vec<u8>),
    TooLong,
}

/// Lee una línea sin pasar de `max` bytes: lo que sobra se descarta hasta el salto de línea.
fn read_line<R: BufRead>(r: &mut R, max: usize) -> std::io::Result<Line> {
    let mut buf = Vec::new();
    let mut too_long = false;
    let mut any = false;
    loop {
        let chunk = r.fill_buf()?;
        if chunk.is_empty() {
            return Ok(match (any, too_long) {
                (false, _) => Line::Eof,
                (true, true) => Line::TooLong,
                (true, false) => Line::Text(buf),
            });
        }
        any = true;
        let nl = chunk.iter().position(|b| *b == b'\n');
        let end = nl.unwrap_or(chunk.len());
        if !too_long {
            if buf.len() + end > max {
                too_long = true;
                buf = Vec::new();
            } else {
                buf.extend_from_slice(&chunk[..end]);
            }
        }
        let consumed = nl.map_or(chunk.len(), |p| p + 1);
        r.consume(consumed);
        if nl.is_some() {
            return Ok(if too_long {
                Line::TooLong
            } else {
                Line::Text(buf)
            });
        }
    }
}

impl<W: Write> Shared<W> {
    fn send(&self, msg: &Value) {
        let mut out = self.out.lock().unwrap_or_else(|e| e.into_inner());
        // Si el cliente cerró su extremo no hay a quién avisar; stdin lo notará con el EOF.
        let _ = writeln!(out, "{msg}").and_then(|()| out.flush());
    }

    fn reply(&self, id: &Value, result: Value) {
        self.send(&json!({"jsonrpc": "2.0", "id": id, "result": result}));
    }

    fn fail(&self, id: &Value, code: i64, message: &str) {
        self.send(
            &json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}}),
        );
    }

    fn state(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn cancel(&self, params: &Value) {
        let Some(id) = params.get("requestId") else {
            return;
        };
        let mut st = self.state();
        if st.inflight.as_ref() == Some(id) {
            mole::request_cancel();
        } else if st.queued.contains(id) && st.cancelled.len() < MAX_CANCELLED_IDS {
            // Solo una llamada ya recibida y aún en cola; un id desconocido se ignora para no
            // descartar una petición posterior que lo reutilice.
            st.cancelled.push(id.clone());
        }
    }

    fn handle(&self, line: &[u8], jobs: &mpsc::Sender<Job>) {
        let msg: Value = match serde_json::from_slice(line) {
            Ok(v) => v,
            Err(_) => return self.fail(&Value::Null, PARSE_ERROR, "JSON inválido"),
        };
        if msg.is_array() {
            return self.fail(
                &Value::Null,
                INVALID_REQUEST,
                "los lotes JSON-RPC no se admiten en MCP 2025-06-18 ni posteriores",
            );
        }
        let Some(obj) = msg.as_object() else {
            return self.fail(
                &Value::Null,
                INVALID_REQUEST,
                "se esperaba un objeto JSON-RPC",
            );
        };
        let id = obj.get("id").filter(|i| i.is_string() || i.is_number());
        let bad_id = obj.contains_key("id") && id.is_none();
        if obj.get("jsonrpc") != Some(&json!("2.0")) || bad_id {
            return self.fail(
                id.unwrap_or(&Value::Null),
                INVALID_REQUEST,
                "no es JSON-RPC 2.0 válido",
            );
        }
        let Some(method) = obj.get("method").and_then(Value::as_str) else {
            // Una respuesta del cliente: este servidor no hace peticiones, no hay nada que casar.
            if id.is_some() {
                return;
            }
            return self.fail(&Value::Null, INVALID_REQUEST, "falta `method`");
        };
        let params = obj.get("params").cloned().unwrap_or(Value::Null);
        let Some(id) = id else {
            if method == "notifications/cancelled" {
                self.cancel(&params);
            }
            // `notifications/initialized` y las desconocidas no llevan respuesta.
            return;
        };
        match method {
            "initialize" => self.initialize(id, &params),
            "ping" => self.reply(id, json!({})),
            "tools/list" => self.reply(id, json!({"tools": self.tools.list()})),
            "tools/call" => self.tools_call(id, &params, jobs),
            _ => self.fail(
                id,
                METHOD_NOT_FOUND,
                &format!("método desconocido: {method}"),
            ),
        }
    }

    fn initialize(&self, id: &Value, params: &Value) {
        let Some(requested) = params.get("protocolVersion").and_then(Value::as_str) else {
            return self.fail(id, INVALID_PARAMS, "falta `protocolVersion`");
        };
        // Misma versión si la conocemos; si no, la más reciente nuestra (el cliente decide).
        let version = SUPPORTED_VERSIONS
            .iter()
            .find(|v| **v == requested)
            .unwrap_or(&SUPPORTED_VERSIONS[0]);
        self.reply(
            id,
            json!({
                "protocolVersion": version,
                "capabilities": {"tools": {"listChanged": false}},
                "serverInfo": {
                    "name": "crewdeck",
                    "title": "Crewdeck",
                    "version": env!("CARGO_PKG_VERSION")
                },
                "_meta": {"crewdeck": {
                    "mcp_schema_version": tools::MCP_SCHEMA_VERSION,
                    "contract_schema_version": crate::contract::SCHEMA_VERSION
                }},
                "instructions": "Crewdeck mantiene el Mac o Linux del usuario sobre Mole. Las herramientas son de solo lectura salvo las `*_apply` (si existen): enseña siempre la vista previa al usuario y aplica solo con su visto bueno explícito. Los resultados siguen el contrato JSON v1 de Crewdeck."
            }),
        );
    }

    fn tools_call(&self, id: &Value, params: &Value, jobs: &mpsc::Sender<Job>) {
        let Some(name) = params.get("name").and_then(Value::as_str) else {
            return self.fail(id, INVALID_PARAMS, "falta `name`");
        };
        let args = params.get("arguments").cloned().unwrap_or(Value::Null);
        if !(args.is_null() || args.is_object()) {
            return self.fail(id, INVALID_PARAMS, "`arguments` debe ser un objeto");
        }
        if !self.tools.has(name) {
            return self.fail(
                id,
                INVALID_PARAMS,
                &format!("herramienta desconocida: {name}"),
            );
        }
        self.state().queued.push(id.clone());
        let _ = jobs.send(Job {
            id: id.clone(),
            name: name.to_string(),
            args,
        });
    }

    fn work(&self, job: Job) {
        {
            let mut st = self.state();
            if let Some(p) = st.queued.iter().position(|q| *q == job.id) {
                st.queued.remove(p);
            }
            if self.closing.load(Ordering::SeqCst) {
                return;
            }
            if let Some(p) = st.cancelled.iter().position(|c| *c == job.id) {
                st.cancelled.remove(p);
                return;
            }
            mole::reset_cancel();
            st.inflight = Some(job.id.clone());
        }
        let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            self.tools.call(&job.name, &job.args)
        }));
        let cancelled = {
            let mut st = self.state();
            st.inflight = None;
            mole::cancel_requested()
        };
        // MCP (utilities/cancellation): de una petición cancelada no se envía respuesta.
        if cancelled {
            return;
        }
        self.reply(&job.id, call_result(outcome));
    }
}

/// `result` de un `tools/call`. Si la herramienta entró en pánico también lleva
/// `structuredContent` (las herramientas declaran `outputSchema`).
fn call_result(outcome: std::thread::Result<tools::Outcome>) -> Value {
    match outcome {
        Ok(o) => json!({
            "content": [{"type": "text", "text": o.text}],
            "structuredContent": o.structured,
            "isError": o.is_error
        }),
        Err(_) => {
            let e = Error::Internal("Error interno de crewdeck mcp".to_string());
            json!({
                "content": [{"type": "text", "text": e.to_string()}],
                "structuredContent": Envelope::failure(e.body()),
                "isError": true
            })
        }
    }
}

/// Sirve MCP hasta el EOF de `input`. Con `cfg.mcp` fija la herramienta publicada y los límites.
/// `output` solo recibe JSON-RPC.
pub fn serve<R, W>(cfg: Config, mut input: R, output: W) -> Result<(), Error>
where
    R: BufRead,
    W: Write + Send + 'static,
{
    let shared = Arc::new(Shared {
        out: Mutex::new(output),
        tools: Tools::new(cfg),
        state: Mutex::new(State::default()),
        closing: AtomicBool::new(false),
    });
    let (jobs, queue) = mpsc::channel::<Job>();
    let (done_tx, done) = mpsc::channel::<()>();
    let worker = {
        let shared = Arc::clone(&shared);
        std::thread::spawn(move || {
            for job in queue {
                shared.work(job);
            }
            let _ = done_tx.send(());
        })
    };
    loop {
        match read_line(&mut input, MAX_REQUEST_BYTES) {
            Ok(Line::Eof) | Err(_) => break,
            Ok(Line::TooLong) => shared.fail(
                &Value::Null,
                INVALID_REQUEST,
                &format!("petición de más de {MAX_REQUEST_BYTES} bytes"),
            ),
            Ok(Line::Text(t)) if t.trim_ascii().is_empty() => {}
            Ok(Line::Text(t)) => shared.handle(&t, &jobs),
        }
    }
    // stdin cerrado = apagado (especificación, lifecycle/stdio): lo que esté en curso termina si
    // es rápido; si no, se cancela y se descarta la cola.
    drop(jobs);
    if done.recv_timeout(EOF_GRACE).is_err() {
        shared.closing.store(true, Ordering::SeqCst);
        mole::request_cancel();
        let _ = done.recv();
    }
    let _ = worker.join();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panic_still_returns_structured_content_valid_for_the_output_schema() {
        let r = call_result(Err(Box::new("boom")));
        assert_eq!(r["isError"], true);
        let schema = Tools::new(Config::default()).list()[0]["outputSchema"].clone();
        args::validate(&schema, &r["structuredContent"]).unwrap();
        assert_eq!(r["structuredContent"]["kind"], "error");
        assert_eq!(r["structuredContent"]["error"]["kind"], "internal");
    }
}
