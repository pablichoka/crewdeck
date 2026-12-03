//! Validación de los argumentos de `tools/call` contra el `inputSchema` de la herramienta.
//! Solo implementa el subconjunto que usan nuestros esquemas (objeto plano, `required`,
//! `additionalProperties: false`, `string`/`integer`/`boolean`, `enum`, límites y `oneOf` de
//! `required`), porque la entrada del agente no es fiable y el esquema anunciado debe ser el
//! que de verdad se aplica.

use serde_json::Value;

pub fn validate(schema: &Value, args: &Value) -> Result<(), String> {
    let obj = args
        .as_object()
        .ok_or_else(|| "los argumentos deben ser un objeto".to_string())?;
    let props = schema.get("properties").and_then(Value::as_object);
    if schema.get("additionalProperties") == Some(&Value::Bool(false)) {
        for k in obj.keys() {
            if props.is_none_or(|p| !p.contains_key(k)) {
                return Err(format!("argumento desconocido: `{k}`"));
            }
        }
    }
    for r in schema
        .get("required")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
    {
        if !obj.contains_key(r) {
            return Err(format!("falta el argumento obligatorio `{r}`"));
        }
    }
    if let Some(variants) = schema.get("oneOf").and_then(Value::as_array) {
        let matching = variants
            .iter()
            .filter(|v| {
                v.get("required")
                    .and_then(Value::as_array)
                    .is_some_and(|req| {
                        req.iter()
                            .filter_map(Value::as_str)
                            .all(|k| obj.contains_key(k))
                    })
            })
            .count();
        if matching != 1 {
            return Err("indica exactamente uno de los argumentos alternativos".to_string());
        }
    }
    for (k, v) in obj {
        if let Some(p) = props.and_then(|p| p.get(k)) {
            check_value(k, p, v)?;
        }
    }
    Ok(())
}

fn check_value(name: &str, schema: &Value, v: &Value) -> Result<(), String> {
    let bad = |what: &str| Err(format!("`{name}` {what}"));
    match schema.get("type").and_then(Value::as_str) {
        Some("string") => {
            let Some(s) = v.as_str() else {
                return bad("debe ser texto");
            };
            if let Some(max) = schema.get("maxLength").and_then(Value::as_u64) {
                if s.chars().count() as u64 > max {
                    return bad(&format!("pasa de {max} caracteres"));
                }
            }
            if let Some(min) = schema.get("minLength").and_then(Value::as_u64) {
                if (s.chars().count() as u64) < min {
                    return bad(&format!("necesita al menos {min} caracteres"));
                }
            }
        }
        Some("integer") => {
            let Some(n) = v.as_i64() else {
                return bad("debe ser un entero");
            };
            if let Some(min) = schema.get("minimum").and_then(Value::as_i64) {
                if n < min {
                    return bad(&format!("debe ser al menos {min}"));
                }
            }
            if let Some(max) = schema.get("maximum").and_then(Value::as_i64) {
                if n > max {
                    return bad(&format!("debe ser como máximo {max}"));
                }
            }
        }
        Some("boolean") if !v.is_boolean() => return bad("debe ser verdadero o falso"),
        _ => {}
    }
    if let Some(en) = schema.get("enum").and_then(Value::as_array) {
        if !en.contains(v) {
            return bad("no es uno de los valores permitidos");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn schema() -> Value {
        json!({
            "type": "object",
            "properties": {
                "path": {"type": "string", "maxLength": 5},
                "depth": {"type": "integer", "minimum": 1, "maximum": 3},
                "flag": {"type": "boolean"}
            },
            "required": ["path"],
            "additionalProperties": false
        })
    }

    #[test]
    fn accepts_valid_and_rejects_each_violation() {
        assert!(validate(&schema(), &json!({"path": "a", "depth": 2, "flag": true})).is_ok());
        for (args, needle) in [
            (json!({}), "obligatorio"),
            (json!({"path": "a", "x": 1}), "desconocido"),
            (json!({"path": 3}), "texto"),
            (json!({"path": "abcdefg"}), "pasa de 5"),
            (json!({"path": "a", "depth": 0}), "al menos 1"),
            (json!({"path": "a", "depth": 4}), "como máximo 3"),
            (json!({"path": "a", "depth": 1.5}), "entero"),
            (json!({"path": "a", "flag": "si"}), "verdadero"),
            (json!([1]), "objeto"),
        ] {
            let e = validate(&schema(), &args).unwrap_err();
            assert!(e.contains(needle), "{args}: {e}");
        }
    }

    #[test]
    fn one_of_required_needs_exactly_one() {
        let s = json!({
            "type": "object",
            "properties": {"path": {"type": "string"}, "extension": {"type": "string"}},
            "oneOf": [{"required": ["path"]}, {"required": ["extension"]}],
            "additionalProperties": false
        });
        assert!(validate(&s, &json!({"path": "a"})).is_ok());
        assert!(validate(&s, &json!({"extension": "a"})).is_ok());
        assert!(validate(&s, &json!({})).is_err());
        assert!(validate(&s, &json!({"path": "a", "extension": "b"})).is_err());
    }
}
