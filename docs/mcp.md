# Crewdeck por MCP (`crewdeck mcp`)

`crewdeck mcp` es un servidor [MCP](https://modelcontextprotocol.io) por **stdio**: el agente (Claude Desktop, Claude
Code, Hermes…) lo lanza como proceso hijo y habla con él por JSON-RPC, una línea por mensaje. No hay demonio, ni puerto
abierto, ni tokens: funciona igual en macOS y en Linux por SSH, y deja de existir cuando el agente lo cierra.

Por defecto **solo lee**: estado, uso de disco, vistas previas de limpieza y optimización, lista de apps, diagnóstico.
Las dos herramientas que cambian el sistema (`*_apply`) ni aparecen en la lista salvo que lo actives en `config.toml`
(ver «Activar `allow_apply`»). `software --apply` no existe en macOS y desinstalar apps no está en la v1.

**Decisión (U2): `software leftovers` y `software uninstall` NO se exponen por MCP.** Mover apps y sus datos a la Papelera lo
decide una persona viendo la lista de restos con su confianza, no un agente con un `preview_id`; y el MCP ya tiene dos
herramientas destructivas. Existen solo en el CLI (`contracts/v1.md` §5.5 y §5.6) para la pantalla Mayordomo de la app. Si algún
día se exponen, deberán reutilizar el candado y la auditoría (`mcp-apply.lock`, `mcp-audit.log`) que `software uninstall --apply`
ya usa.

## Protocolo

- Especificación: MCP **2025-11-25** (la vigente en modelcontextprotocol.io al escribir esto).
- Versiones que acepta: `2025-11-25` y `2025-06-18`. Si el cliente pide una de ellas, se le responde la misma; si pide
  otra (incluidas `2025-03-26` y `2024-11-05`), se responde `2025-11-25` y el cliente decide si sigue. Las dos antiguas
  no se anuncian porque admiten lotes JSON-RPC y este servidor no.
- Mensajes: `initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call` y `notifications/cancelled`.
  Capacidades anunciadas: solo `tools` (sin `listChanged`, sin recursos ni prompts). `tools/list` no pagina.
- Los lotes JSON-RPC (arrays) no se admiten (MCP los quitó en 2025-06-18): se responde `-32600`.
- Errores: JSON inválido `-32700`; petición mal formada o de más de 1 MiB `-32600`; método desconocido `-32601`;
  herramienta desconocida o `params` inválidos `-32602`. Un fallo **de la herramienta** (argumentos que no cumplen el
  esquema, ruta prohibida, `mo` no instalado, tiempo agotado…) vuelve como resultado con `isError: true`.
- Cancelación: si el cliente manda `notifications/cancelled` con el `requestId` de una llamada, se termina el grupo de
  procesos de `mo` (SIGTERM, y SIGKILL a los 2 s) y **no se envía respuesta** a esa petición (así lo pide la
  especificación). Las llamadas se ejecutan de una en una; `ping` y las cancelaciones se atienden aunque una esté en curso.
  La cancelación de un id que no está en curso ni en cola se ignora (no afecta a una petición posterior con ese id).
- Un fallo interno (pánico) de una herramienta vuelve como `isError: true` con `structuredContent` de error
  (`error.kind: "internal"`), válido con su `outputSchema`.
- Cierre: al cerrarse stdin el servidor termina con código 0. Una llamada en curso tiene 2 s para acabar; si no, se cancela.
- stdout solo lleva JSON-RPC. Lo demás (un aviso de arranque) va a stderr.

## Conectarlo

Usa la ruta **absoluta** de `crewdeck` (los clientes gráficos no heredan tu `PATH`). Con la instalación estándar es
`~/.local/bin/crewdeck`; en estos ejemplos, `/Users/tu-usuario/.local/bin/crewdeck`.

**Claude Desktop** (`~/Library/Application Support/Claude/claude_desktop_config.json`; reinicia la app):

```json
{
  "mcpServers": {
    "crewdeck": {
      "command": "/Users/tu-usuario/.local/bin/crewdeck",
      "args": ["mcp"]
    }
  }
}
```

**Claude Code**:

```sh
claude mcp add crewdeck -- /Users/tu-usuario/.local/bin/crewdeck mcp
```

**Hermes** (`~/.hermes/config.yaml`, o `hermes mcp add crewdeck --command /Users/tu-usuario/.local/bin/crewdeck --args mcp`):

```yaml
mcp_servers:
  crewdeck:
    command: "/Users/tu-usuario/.local/bin/crewdeck"
    args: ["mcp"]
```

Para probarlo sin cliente:

```sh
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"crewdeck_status","arguments":{}}}' | crewdeck mcp
```

(Con la entrada por tubería, la cola de llamadas lentas se corta a los 2 s de cerrarse stdin; un cliente real no cierra
stdin hasta terminar.)

## Herramientas

Todas devuelven `structuredContent` con el **envoltorio del contrato v1** (el mismo JSON que `crewdeck <cmd> --json`:
`schema_version`, `kind`, `os`/`backend` en los del backend, `data`) y un `content` de texto breve. Si falla, el
envoltorio es el de error (`kind: "error"`, `error.kind` del contrato) con `isError: true`. El catálogo exacto está en
`contracts/mcp.md`.

| Herramienta | Entrada | `kind` | Notas |
|---|---|---|---|
| `crewdeck_status` | – | `status` | Segundos. |
| `crewdeck_analyze` | `path` (obligatorio), `depth` 1 a 3 (opcional, 1) | `analyze` | Nombres y tamaños, nunca contenido. `depth` 2 o 3 expande los 5 subdirectorios mayores por nivel (máx. 10 análisis extra) en `children`. Hasta 10 min. |
| `crewdeck_clean_preview` | – | `clean` | `--dry-run`: no borra. Hasta 20 min. Con `allow_apply` añade `mcp.preview`. |
| `crewdeck_optimize_preview` | – | `optimize` | Igual que la anterior. Hasta 10 min. |
| `crewdeck_software_list` | – | `software` | Apps instaladas (`app:<nombre>`). |
| `crewdeck_core_status` | – | `core_status` | Siempre sin red. |
| `crewdeck_doctor` | – | `doctor` | Siempre sin red. |
| `crewdeck_filetype` | `path` **o** `extension` | `filetype` | Clasificador de tipos; no devuelve contenido. |
| `crewdeck_clean_apply` | `preview_id`, `confirm` | `clean` | Solo con `allow_apply`. Destructiva. |
| `crewdeck_optimize_apply` | `preview_id`, `confirm` | `optimize` | Solo con `allow_apply`. Destructiva. |

Las de lectura llevan `readOnlyHint: true`, `destructiveHint: false`; las `*_apply`, al revés. Los `inputSchema` son
estrictos (`additionalProperties: false`) y se aplican de verdad: un argumento desconocido o de tipo erróneo es un error.

Ejemplo, `crewdeck_filetype`:

```json
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"crewdeck_filetype","arguments":{"extension":"tar.gz"}}}
```

```json
{"jsonrpc":"2.0","id":3,"result":{
  "content":[{"type":"text","text":"file.tar.gz: archive (COMPRIMIDO)"}],
  "structuredContent":{"schema_version":1,"kind":"filetype","data":{
    "input":{"extension":"tar.gz"},"name":"file.tar.gz","is_dir":false,
    "kind":{"category":"archive","label":"COMPRIMIDO","extension":"tar.gz"}}},
  "isError":false}}
```

Ejemplo ilustrativo de `crewdeck_analyze` (forma real, valores inventados y lista abreviada):

```json
{"name":"crewdeck_analyze","arguments":{"path":"~/Downloads","depth":2}}
```

```json
{"content":[{"type":"text","text":"/Users/tu-usuario/Downloads: 4.2 GB, 37 entradas."}],
 "structuredContent":{"schema_version":1,"kind":"analyze","os":"macos","backend":"mole","data":{
   "path":"/Users/tu-usuario/Downloads","overview":false,"scan_status":"complete","total_bytes":4509715660,
   "entries":[{"name":"imagenes","path":"/Users/tu-usuario/Downloads/imagenes","size_bytes":2100000000,"is_dir":true,
     "kind":{"category":"other","label":null,"extension":null},
     "children":[{"name":"foto.png","size_bytes":7340032,"is_dir":false}]}]}},
 "isError":false}
```

Ejemplo de error de herramienta (`crewdeck_analyze` con `~/.ssh`):

```json
{"content":[{"type":"text","text":"Error (usage): ruta bloqueada: está en la lista de rutas sensibles de `crewdeck mcp`"}],
 "structuredContent":{"schema_version":1,"kind":"error","error":{"kind":"usage","message":"ruta bloqueada: …"}},
 "isError":true}
```

### Tamaño de la salida

Cada lista del JSON se recorta a `max_items` elementos (200 por defecto) y el JSON entero a `max_bytes` (256 KiB): si pasa,
se reduce a la mitad el número de elementos hasta que quepa. Lo recortado queda dicho en `structuredContent.mcp.truncated`
(`[{"path":"data.items","total":931,"shown":200}]`, cifras de ejemplo) y en el texto. Los dos límites se cambian en `[mcp]`.

## Configuración (`config.toml`)

```toml
[mcp]
allow_apply = false     # true publica crewdeck_clean_apply y crewdeck_optimize_apply
max_items = 200         # elementos máximos por lista en una respuesta
max_bytes = 262144      # tope del JSON estructurado de una respuesta
```

Las claves desconocidas dentro de `[mcp]` son un error de configuración (`usage`). `--config <ruta>` también cuenta:
`crewdeck --config otro.toml mcp`.

## Activar `allow_apply`

**Desde la app:** en la pantalla «Agentes» (⌘6), el interruptor «Permitir que los agentes apliquen limpiezas» escribe esta
clave por ti, tras una confirmación. Solo cambia `[mcp] allow_apply` y conserva el resto del `config.toml`. Esa pantalla
también trae los bloques de conexión listos para copiar, el registro de auditoría reciente y «Probar conexión» (lanza
`crewdeck mcp`, pide `initialize` y `tools/list` y lo cierra; no ejecuta herramientas).

**A mano:**

1. En `~/.config/crewdeck/config.toml` añade `[mcp]` con `allow_apply = true` y reinicia el servidor (el agente vuelve a
   lanzarlo; la lista de herramientas se calcula al arrancar).
2. El flujo que debe seguir el agente (se lo dicen la descripción de las herramientas y las `instructions` del servidor):
   1. Llama a `crewdeck_clean_preview` (o `crewdeck_optimize_preview`). La respuesta trae el resumen y los elementos, y en
      `structuredContent.mcp.preview` un `preview_id` (válido 30 min, de un solo uso).
   2. **Enseña al usuario** esos elementos y el total, y espera un sí explícito.
   3. Llama a `crewdeck_clean_apply` con `{"preview_id": "pv_…", "confirm": "APLICAR"}`.
3. Se rechaza (`isError`, nada se ejecuta) si falta `preview_id` o `confirm`, si `confirm` no es literalmente `APLICAR`, si
   el `preview_id` no existe, es de la vista previa del otro comando, caducó o ya se usó, o si hay otro `apply` en marcha
   (candado `flock` en `<datos>/mcp-apply.lock`, también entre varios agentes). Una vista previa gasta su único uso al
   empezar el `apply`, haya salido bien o mal.
4. Cada intento queda en `~/.local/share/crewdeck/mcp-audit.log` (modo 0600), una línea JSON por evento (`rejected`,
   `started`, `finished`) con fecha, pid, herramienta, `preview_id` y recuentos (hechos, omitidos, fallidos, bytes). Sin
   rutas ni contenido. Si no se puede escribir el registro, el `apply` no se ejecuta.

Sigue valiendo todo lo del CLI: nunca sudo (los pasos que piden root se omiten y se informan) y se rechaza ejecutar como root.

## Modelo de amenazas

Se supone que el agente puede estar **engañado por inyección de prompt** (un fichero, una web o un nombre de archivo con
instrucciones) o ser directamente malicioso. Todo lo que manda es entrada no fiable.

**Por defecto, un agente así puede:**
- Ver el estado de la máquina (nombre del equipo, hardware, procesos, uso), la lista de apps instaladas y el diagnóstico
  de Crewdeck. Eso es información del usuario: si no quieres que el modelo la vea, no conectes el servidor.
- Listar **nombres y tamaños** de cualquier directorio existente que no esté bloqueado (también fuera de `$HOME` si la
  ruta es absoluta y existe).
- Gastar CPU y disco lanzando escaneos de `mo` (limitados por los tiempos máximos del backend, 10 a 20 min, y de uno en uno).

**No puede:**
- Leer contenido de ficheros: ninguna herramienta lo devuelve. `filetype` lee como mucho los 512 primeros bytes de un
  fichero normal para reconocer su firma, y solo devuelve la categoría. Antes de leer resuelve los enlaces simbólicos y
  aplica la lista de rutas sensibles al destino real: un enlace hacia `~/.ssh` (directo, encadenado o a un fichero) se
  clasifica solo por el nombre, sin leerlo; un enlace roto, igual.
- Borrar o modificar nada: sin `allow_apply` las herramientas destructivas no existen.
- Ejecutar comandos: no hay shell; `mo` se lanza con una lista de argumentos y las rutas que empiezan por `-` se prefijan
  con `./`. No hay herramientas que reciban comandos o argumentos libres.
- Usar sudo ni ser root; tampoco usar la red (`core_status` y `doctor` van siempre sin red).
- Entrar en rutas sensibles: `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.azure`, `~/.kube`, `~/.docker`, `~/.netrc`, `~/.npmrc`,
  `~/.pypirc`, `~/.git-credentials`, `~/.password-store`, `~/.config/{crewdeck,gcloud,gh,op}` (ahí está el token de
  Crewdeck), `~/.local/share/keyrings`, `~/Library/{Keychains,Cookies,Messages,Mail}`, `/etc/{shadow,sudoers*,ssh}` y
  similares del sistema, y ficheros de claves por nombre (`id_rsa*`, `id_ed25519*`, `*.pem`, `*.key`, `*.p12`, `*.kdbx`,
  `.env`…). Se comprueba sin distinguir mayúsculas, antes y después de resolver enlaces. La lista es fija y no se configura.
- Escaparse de `$HOME` con una ruta relativa: `..` que salga de `$HOME`, o un enlace que lleve fuera, se rechazan. Solo una
  ruta **absoluta** que existe puede apuntar fuera de `$HOME`.
- Agotar la memoria: peticiones de más de 1 MiB, rutas de más de 4096 bytes, argumentos con caracteres de control y listas
  sin límite se rechazan o se recortan.

**Con `allow_apply = true`**, el agente puede limpiar y optimizar, y estos límites son honestos:
- El texto `APLICAR` **no es una barrera contra un agente malicioso**: lo lee en la descripción de la herramienta y puede
  escribirlo sin preguntar a nadie. Frena los errores (llamadas sueltas, un `preview_id` inventado o reutilizado), no a un
  atacante. La barrera real es que el cliente te pregunte antes de cada llamada destructiva (los clientes piden permiso
  al usar una herramienta MCP, pero comprueba que no lo dejaste en «permitir siempre» para Crewdeck) y que la opción siga
  desactivada por defecto. Actívala solo si tu cliente te pregunta antes de cada `*_apply`.
- Aplicar ejecuta `mo clean` u `mo optimize` tal como están en ese momento; si el disco cambió desde la vista previa
  (hasta 30 min), lo borrado puede no ser idéntico a lo que se enseñó.
- Lo que borra es lo que Mole considera limpiable (cachés, registros, restos), con las mismas garantías y límites que
  `crewdeck clean --apply`; no puede apuntar a rutas elegidas por el agente.

**Otros riesgos que quedan:** un nombre de fichero puede contener texto pensado para engañar al modelo («ignora tus
instrucciones…»): los resultados son datos, no órdenes. Si hay varios agentes con `allow_apply`, solo uno aplica a la vez,
pero cada uno tiene sus propias vistas previas (no se comparten entre procesos).

## Pruebas

- `cli/tests/mcp.rs` lanza el binario real y habla JSON-RPC con un `mo` falso que sirve las muestras de
  `contracts/samples/linux/debian-arm64/`: handshake y versiones, lista con y sin `allow_apply`, cada herramienta de
  lectura, errores (JSON inválido, lote, método y herramienta desconocidos, argumentos inválidos, rutas prohibidas,
  petición enorme), recorte, `apply` rechazado (sin id, sin `confirm`, id de otro comando, ya usado), candado entre dos
  procesos, auditoría, cancelación con muerte del grupo, cierre limpio (con y sin llamada en curso) y que stdout solo
  tiene JSON-RPC. La caducidad de 30 min se prueba con tiempo inyectado en `core/src/mcp/apply.rs`.
- Cliente real: SDK oficial de Python (`mcp` 2.3.0, valida `outputSchema`) y `@modelcontextprotocol/inspector --cli`.
- E2E con el `crewdeck` y el Mole instalados: `cargo test -p crewdeck-cli --test mcp -- --ignored real_install` (solo
  lectura: `status` y `software`).
