//! 1b.4: test de datos de `core/data/filetypes.toml` y `filetypes.overrides.toml`.

use crewdeck_core::filetype::{
    glob_matches, parse_data, Catalog, DataFile, BUILTIN_DATA, BUILTIN_OVERRIDES,
};
use std::collections::{HashMap, HashSet};
use std::path::Path;

const PLAN_CATEGORIES: [&str; 23] = [
    "image",
    "video",
    "audio",
    "document",
    "book",
    "code",
    "data",
    "config",
    "database",
    "archive",
    "disk_image",
    "installer",
    "app",
    "executable",
    "font",
    "design",
    "vm",
    "key",
    "mail",
    "log",
    "temp",
    "backup",
    "system",
];

fn files() -> [(&'static str, DataFile); 2] {
    [
        ("filetypes.toml", parse_data(BUILTIN_DATA).unwrap()),
        (
            "filetypes.overrides.toml",
            parse_data(BUILTIN_OVERRIDES).unwrap(),
        ),
    ]
}

fn all_labels() -> HashMap<String, String> {
    let mut labels = HashMap::new();
    for (_, f) in files() {
        labels.extend(f.categories.into_iter().map(|(k, v)| (k, v.label)));
    }
    labels
}

#[test]
fn every_referenced_category_exists() {
    let labels = all_labels();
    for (file, f) in files() {
        let path_cats: HashMap<String, String> = f
            .paths
            .iter()
            .map(|(k, r)| (k.clone(), r.category().to_string()))
            .collect();
        for (table, map) in [
            ("extensions", &f.extensions),
            ("compound", &f.compound),
            ("names", &f.names),
            ("paths", &path_cats),
        ] {
            for (key, cat) in map {
                assert!(
                    labels.contains_key(cat),
                    "{file} [{table}] {key:?} usa la categoría inexistente {cat:?}"
                );
            }
        }
    }
    assert!(!labels.contains_key("other"), "`other` no lleva etiqueta");
}

#[test]
fn labels_are_uppercase_and_short() {
    for (id, label) in all_labels() {
        assert!(
            !label.is_empty() && label.chars().count() <= 16,
            "{id}: {label:?}"
        );
        assert!(
            label.chars().all(|c| !c.is_lowercase()),
            "{id}: la etiqueta {label:?} debe ir en mayúsculas"
        );
    }
}

#[test]
fn no_duplicate_keys_across_tables() {
    for (file, f) in files() {
        let mut seen: HashSet<&str> = HashSet::new();
        for key in f
            .extensions
            .keys()
            .chain(f.compound.keys())
            .chain(f.names.keys())
        {
            assert!(
                seen.insert(key),
                "{file}: clave repetida entre tablas: {key:?}"
            );
        }
    }
}

#[test]
fn key_shapes() {
    for (file, f) in files() {
        for k in f.extensions.keys() {
            assert!(
                !k.is_empty() && !k.contains('.') && *k == k.to_lowercase(),
                "{file}: extensión {k:?} (minúsculas, sin punto)"
            );
        }
        for k in f.compound.keys() {
            assert!(
                k.contains('.')
                    && !k.starts_with('.')
                    && !k.ends_with('.')
                    && *k == k.to_lowercase(),
                "{file}: compuesta {k:?} (minúsculas, con punto interior)"
            );
        }
        for k in f.names.keys() {
            assert!(!k.is_empty() && !k.contains('/'), "{file}: nombre {k:?}");
        }
    }
}

#[test]
fn generated_file_has_all_plan_categories_and_thousands_of_extensions() {
    let generated = parse_data(BUILTIN_DATA).unwrap();
    for c in PLAN_CATEGORIES {
        assert!(
            generated.categories.contains_key(c),
            "falta la categoría {c}"
        );
    }
    assert_eq!(generated.categories.len(), PLAN_CATEGORIES.len());
    assert!(
        generated.extensions.len() >= 2000,
        "{}",
        generated.extensions.len()
    );
}

#[test]
fn generated_header_names_sources_and_versions() {
    let header: String = BUILTIN_DATA
        .lines()
        .take_while(|l| l.starts_with('#') || l.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    for needle in [
        "Linguist v",
        "shared-mime-info ",
        "MIT",
        "GPL-2.0-or-later",
        "sources.lock.json",
    ] {
        assert!(
            header.contains(needle),
            "la cabecera no menciona {needle:?}"
        );
    }
}

#[test]
fn builtin_catalog_loads() {
    Catalog::from_toml(BUILTIN_DATA, BUILTIN_OVERRIDES).unwrap();
}

#[test]
fn path_rules_and_default_exclusions_are_well_formed() {
    for (file, f) in files() {
        for pattern in f.paths.keys().chain(f.coverage_exclude.keys()) {
            glob_matches(pattern, Path::new("/x"), None)
                .unwrap_or_else(|e| panic!("{file}: patrón {pattern:?} inválido: {e}"));
        }
        for (pattern, reason) in &f.coverage_exclude {
            assert!(!reason.trim().is_empty(), "{file}: {pattern:?} sin motivo");
        }
    }
    let ov = parse_data(BUILTIN_OVERRIDES).unwrap();
    assert!(ov.paths.len() >= 20, "{}", ov.paths.len());
    assert!(!ov.coverage_exclude.is_empty());
}

#[test]
fn no_personal_paths_in_the_data() {
    // Los datos van al repo: nada de usuarios ni proyectos concretos.
    for text in [BUILTIN_DATA, BUILTIN_OVERRIDES] {
        for needle in ["/Users/", "AITalentum"] {
            assert!(!text.contains(needle), "datos con {needle:?}");
        }
    }
    // Y el usuario real de esta máquina, leído en ejecución (el literal no se escribe en el repo).
    let real = std::env::var("USER")
        .ok()
        .or_else(|| {
            std::process::Command::new("whoami")
                .output()
                .ok()
                .and_then(|o| String::from_utf8(o.stdout).ok())
        })
        .map(|u| u.trim().to_string())
        .unwrap_or_default();
    if real.len() < 4 || real == "user" || real == "root" {
        eprintln!(
            "AVISO: usuario ambiguo (marcador `user`, root o muy corto); se omite la comprobación"
        );
        return;
    }
    for text in [BUILTIN_DATA, BUILTIN_OVERRIDES] {
        assert!(!text.contains(&real), "los datos contienen el usuario real");
    }
}
