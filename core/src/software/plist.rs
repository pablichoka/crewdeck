//! Lectura mínima de `Contents/Info.plist`: solo las tres cadenas de primer nivel que hacen
//! falta (`CFBundleIdentifier`, `CFBundleName`, `CFBundleDisplayName`). Sin dependencias:
//! un plist XML se lee a mano; uno binario (`bplist`) se pasa antes por `plutil` (macOS).

use crate::error::Error;
use std::path::Path;
use std::process::Command;

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Info {
    pub bundle_id: Option<String>,
    pub names: Vec<String>,
}

pub fn read(app: &Path) -> Result<Info, Error> {
    let file = app.join("Contents").join("Info.plist");
    let bytes = std::fs::read(&file)
        .map_err(|e| Error::Usage(format!("{}: no se pudo leer ({e})", file.display())))?;
    let xml = if bytes.starts_with(b"bplist") {
        let out = Command::new("plutil")
            .args(["-convert", "xml1", "-o", "-", "--"])
            .arg(&file)
            .output()
            .map_err(|e| Error::Internal(format!("plutil: {e}")))?;
        if !out.status.success() {
            return Err(Error::Usage(format!(
                "{}: plist binario ilegible",
                file.display()
            )));
        }
        String::from_utf8_lossy(&out.stdout).into_owned()
    } else {
        String::from_utf8_lossy(&bytes).into_owned()
    };
    Ok(parse_xml(&xml))
}

pub fn parse_xml(xml: &str) -> Info {
    let mut names = Vec::new();
    for key in ["CFBundleName", "CFBundleDisplayName"] {
        if let Some(n) = string_for(xml, key) {
            if !names.iter().any(|x: &String| x.eq_ignore_ascii_case(&n)) {
                names.push(n);
            }
        }
    }
    Info {
        bundle_id: string_for(xml, "CFBundleIdentifier"),
        names,
    }
}

/// Primer `<key>K</key>` seguido (salvo espacios) de `<string>…</string>`.
fn string_for(xml: &str, key: &str) -> Option<String> {
    let needle = format!("<key>{key}</key>");
    let mut from = 0;
    while let Some(i) = xml[from..].find(&needle) {
        let after = from + i + needle.len();
        let rest = xml[after..].trim_start();
        if let Some(body) = rest.strip_prefix("<string>") {
            let end = body.find("</string>")?;
            let v = unescape(body[..end].trim());
            return (!v.is_empty()).then_some(v);
        }
        from = after;
    }
    None
}

fn unescape(s: &str) -> String {
    s.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
}
