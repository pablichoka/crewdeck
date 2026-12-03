//! Validación de rutas que llegan del agente (entrada no fiable). Ningún camino de este módulo
//! lee contenido de ficheros: solo decide si una ruta se puede entregar a `mo analyze` o al
//! clasificador.

use crate::error::Error;
use std::path::{Component, Path, PathBuf};

pub const MAX_PATH_BYTES: usize = 4096;

/// Rutas bajo `$HOME` que `analyze` no recorre: claves, credenciales y el token de Crewdeck.
const BLOCKED_IN_HOME: &[&str] = &[
    ".ssh",
    ".gnupg",
    ".aws",
    ".azure",
    ".kube",
    ".docker",
    ".netrc",
    ".npmrc",
    ".pypirc",
    ".git-credentials",
    ".password-store",
    ".config/crewdeck",
    ".config/gcloud",
    ".config/gh",
    ".config/op",
    ".local/share/keyrings",
    "Library/Keychains",
    "Library/Cookies",
    "Library/Messages",
    "Library/Mail",
];

/// Rutas absolutas del sistema con secretos (también su forma `/private` de macOS).
const BLOCKED_ABSOLUTE: &[&str] = &[
    "/etc/shadow",
    "/etc/gshadow",
    "/etc/sudoers",
    "/etc/sudoers.d",
    "/etc/ssh",
    "/etc/ssl/private",
    "/private/etc/sudoers",
    "/private/etc/sudoers.d",
    "/private/etc/ssh",
    "/var/db/dslocal",
    "/private/var/db/dslocal",
    "/root",
];

fn blocked_message() -> Error {
    Error::Usage(
        "ruta bloqueada: está en la lista de rutas sensibles de `crewdeck mcp`".to_string(),
    )
}

/// Ficheros de claves por nombre, estén donde estén.
fn sensitive_file_name(name: &str) -> bool {
    let n = name.to_lowercase();
    ["id_rsa", "id_ed25519", "id_ecdsa", "id_dsa"]
        .iter()
        .any(|p| n.starts_with(p))
        || [
            ".pem",
            ".key",
            ".p12",
            ".pfx",
            ".kdbx",
            ".keychain",
            ".keychain-db",
        ]
        .iter()
        .any(|s| n.ends_with(s))
        || n == ".env"
        || n.starts_with(".env.")
}

fn lower(p: &Path) -> PathBuf {
    PathBuf::from(p.to_string_lossy().to_lowercase())
}

/// `true` si `path` es una ruta sensible o cuelga de una. Se compara sin distinguir
/// mayúsculas (APFS) y contra `$HOME` tal cual y canonizado.
pub fn is_blocked(path: &Path, homes: &[&Path]) -> bool {
    if path
        .file_name()
        .is_some_and(|n| sensitive_file_name(&n.to_string_lossy()))
    {
        return true;
    }
    let p = lower(path);
    if BLOCKED_ABSOLUTE
        .iter()
        .any(|b| p.starts_with(lower(Path::new(b))))
    {
        return true;
    }
    homes.iter().any(|h| {
        BLOCKED_IN_HOME
            .iter()
            .any(|b| p.starts_with(lower(&h.join(b))))
    })
}

/// Resultado de normalizar sin tocar el disco.
#[derive(Debug, PartialEq, Eq)]
pub struct Lexical {
    pub path: PathBuf,
    /// `~`, `~/x` o relativa: debe quedar dentro de `$HOME` también tras resolver enlaces.
    pub inside_home: bool,
}

fn check_raw(raw: &str) -> Result<(), Error> {
    if raw.is_empty() {
        return Err(Error::Usage("la ruta está vacía".to_string()));
    }
    if raw.len() > MAX_PATH_BYTES {
        return Err(Error::Usage(format!(
            "la ruta pasa de {MAX_PATH_BYTES} bytes"
        )));
    }
    if raw.chars().any(char::is_control) {
        return Err(Error::Usage(
            "la ruta lleva caracteres de control".to_string(),
        ));
    }
    Ok(())
}

/// Expande `~`, resuelve las relativas contra `$HOME` y quita `.` y `..` sin tocar el disco.
/// Una relativa que con `..` sale de `$HOME` se rechaza.
pub fn lexical(raw: &str, home: &Path) -> Result<Lexical, Error> {
    check_raw(raw)?;
    let given = Path::new(raw);
    let (base, rest, inside_home) = if raw == "~" {
        (home.to_path_buf(), PathBuf::new(), true)
    } else if let Some(r) = raw.strip_prefix("~/") {
        (home.to_path_buf(), PathBuf::from(r), true)
    } else if given.is_absolute() {
        (PathBuf::from("/"), given.to_path_buf(), false)
    } else {
        (home.to_path_buf(), given.to_path_buf(), true)
    };
    let mut parts: Vec<std::ffi::OsString> = Vec::new();
    for c in rest.components() {
        match c {
            Component::Normal(n) => parts.push(n.to_os_string()),
            Component::ParentDir => {
                if parts.pop().is_none() && inside_home {
                    return Err(Error::Usage(
                        "la ruta relativa sale de $HOME con `..`".to_string(),
                    ));
                }
            }
            Component::CurDir | Component::RootDir | Component::Prefix(_) => {}
        }
    }
    Ok(Lexical {
        path: parts.iter().fold(base, |acc, p| acc.join(p)),
        inside_home,
    })
}

fn home_dir() -> Result<PathBuf, Error> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
        .ok_or_else(|| Error::Usage("HOME no está definido".to_string()))
}

/// Ruta para `analyze`: debe existir; se entrega canonizada. Las `~` y relativas no pueden
/// salir de `$HOME` ni por un enlace; una absoluta existente sí se acepta. Las rutas
/// sensibles se rechazan antes y después de resolver enlaces.
pub fn resolve_existing(raw: &str) -> Result<PathBuf, Error> {
    resolve_existing_in(raw, &home_dir()?)
}

pub fn resolve_existing_in(raw: &str, home: &Path) -> Result<PathBuf, Error> {
    let lex = lexical(raw, home)?;
    let home_real = std::fs::canonicalize(home).unwrap_or_else(|_| home.to_path_buf());
    let homes = [home, home_real.as_path()];
    if is_blocked(&lex.path, &homes) {
        return Err(blocked_message());
    }
    let real = std::fs::canonicalize(&lex.path)
        .map_err(|_| Error::Usage("la ruta no existe o no es accesible".to_string()))?;
    if lex.inside_home && !real.starts_with(&home_real) {
        return Err(Error::Usage(
            "la ruta resuelve a un destino fuera de $HOME (enlace simbólico)".to_string(),
        ));
    }
    if is_blocked(&real, &homes) {
        return Err(blocked_message());
    }
    Ok(real)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    struct Tmp(PathBuf);
    impl Tmp {
        fn new(tag: &str) -> Tmp {
            let p =
                std::env::temp_dir().join(format!("crewdeck-safety-{tag}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&p);
            std::fs::create_dir_all(&p).unwrap();
            Tmp(std::fs::canonicalize(&p).unwrap())
        }
    }
    impl Drop for Tmp {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn msg(r: Result<PathBuf, Error>) -> String {
        r.unwrap_err().to_string()
    }

    #[test]
    fn relative_and_tilde_resolve_inside_home() {
        let t = Tmp::new("rel");
        let home = t.0.join("home");
        std::fs::create_dir_all(home.join("a/b")).unwrap();
        assert_eq!(resolve_existing_in("a/b", &home).unwrap(), home.join("a/b"));
        assert_eq!(
            resolve_existing_in("~/a/./b", &home).unwrap(),
            home.join("a/b")
        );
        assert_eq!(
            resolve_existing_in("a/b/../b", &home).unwrap(),
            home.join("a/b")
        );
        assert_eq!(resolve_existing_in("~", &home).unwrap(), home);
    }

    #[test]
    fn dotdot_that_escapes_home_is_rejected() {
        let t = Tmp::new("dotdot");
        let home = t.0.join("home");
        std::fs::create_dir_all(&home).unwrap();
        assert!(msg(resolve_existing_in("../x", &home)).contains("sale de $HOME"));
        assert!(msg(resolve_existing_in("a/../../x", &home)).contains("sale de $HOME"));
        assert!(msg(resolve_existing_in("~/../x", &home)).contains("sale de $HOME"));
    }

    #[test]
    fn absolute_existing_path_outside_home_is_allowed() {
        let t = Tmp::new("abs");
        let home = t.0.join("home");
        let other = t.0.join("other");
        std::fs::create_dir_all(&home).unwrap();
        std::fs::create_dir_all(&other).unwrap();
        assert_eq!(
            resolve_existing_in(other.to_str().unwrap(), &home).unwrap(),
            other
        );
        assert!(msg(resolve_existing_in("/no/existe/seguro", &home)).contains("no existe"));
    }

    #[test]
    fn symlink_out_of_home_is_rejected_for_relative_but_not_for_absolute() {
        let t = Tmp::new("link");
        let home = t.0.join("home");
        let outside = t.0.join("outside");
        std::fs::create_dir_all(&home).unwrap();
        std::fs::create_dir_all(&outside).unwrap();
        symlink(&outside, home.join("salida")).unwrap();
        assert!(msg(resolve_existing_in("salida", &home)).contains("fuera de $HOME"));
        assert!(msg(resolve_existing_in("~/salida", &home)).contains("fuera de $HOME"));
        let abs = home.join("salida");
        assert_eq!(
            resolve_existing_in(abs.to_str().unwrap(), &home).unwrap(),
            outside
        );
    }

    #[test]
    fn sensitive_paths_are_blocked_even_through_links_and_case() {
        let t = Tmp::new("block");
        let home = t.0.join("home");
        for d in [".ssh", ".config/crewdeck", ".gnupg/private-keys-v1.d"] {
            std::fs::create_dir_all(home.join(d)).unwrap();
        }
        for p in [
            ".ssh",
            "~/.ssh",
            ".config/crewdeck",
            ".gnupg/private-keys-v1.d",
            ".SSH",
        ] {
            assert!(
                msg(resolve_existing_in(p, &home)).contains("bloqueada"),
                "{p}"
            );
        }
        let abs = home.join(".ssh");
        assert!(msg(resolve_existing_in(abs.to_str().unwrap(), &home)).contains("bloqueada"));
        // Un enlace dentro de $HOME hacia ~/.ssh: se bloquea tras resolverlo.
        symlink(home.join(".ssh"), home.join("atajo")).unwrap();
        assert!(msg(resolve_existing_in("atajo", &home)).contains("bloqueada"));
        // Y por `..` que vuelve a entrar.
        assert!(msg(resolve_existing_in("x/../.ssh", &home)).contains("bloqueada"));
    }

    #[test]
    fn key_file_names_are_blocked_anywhere() {
        let t = Tmp::new("keys");
        let home = t.0.join("home");
        std::fs::create_dir_all(&home).unwrap();
        for f in [
            "id_ed25519",
            "server.PEM",
            "cert.key",
            ".env",
            ".env.production",
            "a.kdbx",
        ] {
            std::fs::write(home.join(f), b"x").unwrap();
            assert!(
                msg(resolve_existing_in(f, &home)).contains("bloqueada"),
                "{f}"
            );
        }
        std::fs::write(home.join("notas.txt"), b"x").unwrap();
        assert!(resolve_existing_in("notas.txt", &home).is_ok());
    }

    #[test]
    fn malformed_input_is_rejected() {
        let home = Path::new("/h");
        assert!(lexical("", home).is_err());
        assert!(lexical("a\0b", home).is_err());
        assert!(lexical("a\nb", home).is_err());
        assert!(lexical(&"a".repeat(MAX_PATH_BYTES + 1), home).is_err());
        assert_eq!(lexical("~/x/../y", home).unwrap().path, Path::new("/h/y"));
        assert!(!lexical("/etc/../tmp", home).unwrap().inside_home);
        assert_eq!(
            lexical("/etc/../tmp", home).unwrap().path,
            Path::new("/tmp")
        );
    }
}
