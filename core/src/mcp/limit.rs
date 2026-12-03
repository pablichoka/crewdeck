//! Tamaño de salida acotado: recorta las listas de un JSON y deja constancia de lo recortado.

use serde_json::{json, Value};

fn cut(v: &mut Value, path: &str, limit: usize, notes: &mut Vec<Value>) {
    match v {
        Value::Array(a) => {
            if a.len() > limit {
                notes.push(json!({"path": path, "total": a.len(), "shown": limit}));
                a.truncate(limit);
            }
            for (i, x) in a.iter_mut().enumerate() {
                cut(x, &format!("{path}[{i}]"), limit, notes);
            }
        }
        Value::Object(o) => {
            for (k, x) in o.iter_mut() {
                let child = if path.is_empty() {
                    k.clone()
                } else {
                    format!("{path}.{k}")
                };
                cut(x, &child, limit, notes);
            }
        }
        _ => {}
    }
}

/// Recorta cada lista a `max_items` y, si el JSON sigue pasando de `max_bytes`, vuelve a
/// intentarlo con la mitad de elementos hasta que quepa (o quede uno por lista). Devuelve el
/// valor y las listas recortadas (`path`, `total`, `shown`).
pub fn truncate(v: &Value, max_items: usize, max_bytes: usize) -> (Value, Vec<Value>) {
    let mut limit = max_items.max(1);
    loop {
        let mut out = v.clone();
        let mut notes = Vec::new();
        cut(&mut out, "", limit, &mut notes);
        let size = serde_json::to_string(&out).map_or(0, |s| s.len());
        if size <= max_bytes || limit == 1 {
            return (out, notes);
        }
        limit = (limit / 2).max(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_over_the_limit_are_cut_with_a_note() {
        let v = json!({"items": [1,2,3,4,5], "n": {"deep": [1,2,3]}, "short": [1]});
        let (out, notes) = truncate(&v, 2, usize::MAX);
        assert_eq!(out["items"], json!([1, 2]));
        assert_eq!(out["n"]["deep"], json!([1, 2]));
        assert_eq!(out["short"], json!([1]));
        assert!(notes.contains(&json!({"path": "items", "total": 5, "shown": 2})));
        assert!(notes.contains(&json!({"path": "n.deep", "total": 3, "shown": 2})));
        assert_eq!(notes.len(), 2);
    }

    #[test]
    fn within_limits_nothing_changes() {
        let v = json!({"items": [1, 2]});
        let (out, notes) = truncate(&v, 10, 1000);
        assert_eq!(out, v);
        assert!(notes.is_empty());
    }

    #[test]
    fn byte_cap_halves_until_it_fits() {
        let v = json!({"items": (0..100).map(|i| format!("elemento-{i:03}")).collect::<Vec<_>>()});
        let (out, notes) = truncate(&v, 100, 200);
        let size = serde_json::to_string(&out).unwrap().len();
        assert!(size <= 200, "{size}");
        assert!(out["items"].as_array().unwrap().len() < 100);
        assert_eq!(notes[0]["total"], 100);
    }
}
