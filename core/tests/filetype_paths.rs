//! R23: reglas por ruta (`[paths]`), `.file` y cachés. Todo con rutas sintéticas.

use crewdeck_core::filetype::{classify, glob_matches, Catalog};
use std::path::Path;

const HOME: &str = "/home/dev";

fn cat(path: &str) -> String {
    Catalog::builtin()
        .classify_path(Path::new(path), Some(Path::new(HOME)), false, None)
        .category
}

fn matches(pattern: &str, path: &str) -> bool {
    glob_matches(pattern, Path::new(path), Some(Path::new(HOME))).unwrap()
}

#[test]
fn glob_is_anchored_to_components() {
    // `~` es el home; sin ancla (`~/`, `/` o `**/`) el patrón no es válido.
    assert!(matches("~/.npm/_cacache/**", "/home/dev/.npm/_cacache/x/y"));
    assert!(!matches(
        "~/.npm/_cacache/**",
        "/home/other/.npm/_cacache/x"
    ));
    assert!(!matches(
        "~/.npm/_cacache/**",
        "/home/dev/sub/.npm/_cacache/x"
    ));
    assert!(matches("/var/lib/mysql/**", "/var/lib/mysql/ibdata1"));
    assert!(!matches("/var/lib/mysql/**", "/opt/var/lib/mysql/ibdata1"));
    assert!(matches("**/pg_wal/**", "/a/b/pg_wal/0001"));
    assert!(matches("**/pg_wal/**", "pg_wal/0001"));
    // `*` no cruza componentes ni completa medio nombre sin querer.
    assert!(matches("**/postgres*/data/**", "/a/postgresql-16/data/x"));
    assert!(!matches("**/postgres*/data/**", "/a/notpostgres/data/x"));
    assert!(!matches("**/postgres*/data/**", "/a/postgres/sub/data/x"));
    // `**` final exige al menos un componente; `**` intermedio admite cero.
    assert!(!matches("**/pgdata/**", "/a/pgdata"));
    assert!(matches(
        "~/Library/**/Cache/**",
        "/home/dev/Library/Cache/x"
    ));
    assert!(matches(
        "~/Library/**/Cache/**",
        "/home/dev/Library/Application Support/App/Cache/x"
    ));
    // Distingue mayúsculas.
    assert!(!matches(
        "~/Library/Caches/**",
        "/home/dev/library/caches/x"
    ));
}

#[test]
fn glob_without_home_never_matches_tilde_and_bad_patterns_fail() {
    assert!(!glob_matches("~/x/**", Path::new("/home/dev/x/y"), None).unwrap());
    for bad in [
        "relative/x/**",
        "~x/y",
        "",
        "/a//b",
        "**/a**b/x",
        "/a/**/**/x",
    ] {
        assert!(
            glob_matches(bad, Path::new("/a/b"), Some(Path::new(HOME))).is_err(),
            "{bad:?} debería ser inválido"
        );
    }
}

#[test]
fn postgres_data_without_extension_is_database() {
    for p in [
        "/home/dev/proj/postgres/data/base/16384/2619",
        "/home/dev/proj/postgres-data/base/16384/16385",
        "/home/dev/proj/pgdata/base/1/1259",
        "/srv/postgresql/data/global/1262",
        "/var/lib/postgresql/16/main/base/1/1259",
        "/opt/homebrew/var/postgresql@16/base/1/1259",
        "/home/dev/proj/anything/pg_wal/000000010000000000000001",
        "/home/dev/proj/anything/pg_xact/0000",
    ] {
        assert_eq!(cat(p), "database", "{p}");
    }
}

#[test]
fn generic_data_directories_are_not_database() {
    for p in [
        "/home/dev/proj/data/blob",
        "/home/dev/proj/data/base/1/2",
        "/home/dev/proj/notpostgres/data/blob",
        "/home/dev/proj/postgres/dataset/blob",
        "/home/dev/proj/postgres/data", // el fichero se llama `data`
        "/home/dev/proj/base/1/2",
        "/home/dev/proj/mysql-notes/readme-no-ext",
        "/home/dev/proj/redis/config-no-ext",
    ] {
        assert_eq!(cat(p), "other", "{p}");
    }
}

#[test]
fn other_database_engines_and_search_indexes() {
    for p in [
        "/usr/local/var/mysql/ibdata1",
        "/var/lib/mysql/mysql/user",
        "/home/dev/proj/mysql/data/ib_logfile0",
        "/home/dev/proj/mariadb/data/aria_log.00000001",
        "/opt/homebrew/var/db/redis/appendonlydir/blob",
        "/home/dev/proj/redis/data/blob",
        "/data/db/collection-0-123",
        "/home/dev/proj/mongodb/data/WiredTiger.wt0",
        "/home/dev/proj/elasticsearch/data/nodes/0/indices/abc/0/index/_0",
        "/home/dev/proj/opensearch/data/nodes/0/node.lock0",
        "/home/dev/proj/typesense/state/log/000001",
        "/home/dev/proj/infra/supabase/volumes/db/data/base/1/1259",
        "/home/dev/Library/Application Support/App/IndexedDB/https_x_0.leveldb/CURRENT0",
    ] {
        assert_eq!(cat(p), "database", "{p}");
    }
}

#[test]
fn known_name_or_extension_beats_the_fallback_rule() {
    assert_eq!(cat("/srv/postgres/data/postgresql.conf"), "config");
    assert_eq!(cat("/srv/postgres/data/dump.sql"), "code");
    assert_eq!(cat("/home/dev/Library/Caches/App/logo.png"), "image");
}

#[test]
fn cache_paths_are_temp_only_when_the_path_says_so() {
    for p in [
        "/home/dev/Library/Caches/com.example.app/blob",
        "/home/dev/.npm/_cacache/content-v2/sha512/ab/cd/ef0123",
        "/home/dev/.cache/huggingface/hub/models--x--y/blobs/0123abcd",
        "/home/dev/Library/Application Support/App/Cache/Cache_Data/f_000001",
        "/home/dev/Library/Application Support/App/Code Cache/js/abc_0",
        "/home/dev/Library/Application Support/App/GPUCache/data_0",
        "/home/dev/Library/Application Support/App/Service Worker/CacheStorage/x/y",
        "/home/dev/Library/Application Support/Firefox/Profiles/p/cache2/entries/ABC123",
        "/home/dev/proj/here_data/graph-cache/nodes",
    ] {
        assert_eq!(cat(p), "temp", "{p}");
    }
    for p in [
        "/home/dev/Library/Application Support/App/Notes/f_000001",
        "/home/dev/Library/Application Support/App/state",
        "/home/dev/proj/Library/Caches/x", // no cuelga del home
        "/home/other/Library/Caches/x",    // home ajeno: la ruta no dice que sea de este usuario
        "/home/dev/.cache-notes/x",
    ] {
        assert_eq!(cat(p), "other", "{p}");
    }
}

#[test]
fn dot_file_is_opaque_data_and_the_player_cache_is_temp() {
    assert_eq!(classify("a1b2c3.file", false, None).category, "data");
    assert_eq!(cat("/home/dev/proj/blob.file"), "data");
    let spotify = "/home/dev/Library/Application Support/Spotify/PersistentCache/Storage";
    assert_eq!(cat(&format!("{spotify}/a1b2c3.file")), "temp");
    // La regla de ruta con prioridad gana también a una extensión conocida.
    assert_eq!(cat(&format!("{spotify}/cover.png")), "temp");
    // …pero no a un nombre exacto.
    assert_eq!(cat(&format!("{spotify}/.DS_Store")), "system");
    // El resto de Spotify no se toca.
    assert_eq!(
        cat("/home/dev/Library/Application Support/Spotify/prefs"),
        "other"
    );
}

#[test]
fn directories_and_name_only_classify_ignore_path_rules() {
    let c = Catalog::builtin();
    let k = c.classify_path(
        Path::new("/home/dev/Library/Caches/x"),
        Some(Path::new(HOME)),
        true,
        None,
    );
    assert_eq!(k.category, "other");
    assert_eq!(classify("0001", false, None).category, "other");
}

#[test]
fn extension_is_kept_in_kind_when_a_path_rule_applies() {
    let k = Catalog::builtin().classify_path(
        Path::new("/srv/postgres/data/base/1/blob.zzz9"),
        None,
        false,
        None,
    );
    assert_eq!(
        (k.category.as_str(), k.extension.as_deref()),
        ("database", Some("zzz9"))
    );
    assert_eq!(k.label.as_deref(), Some("BASE DE DATOS"));
}

const BASE: &str = r#"
schema_version = 1
[categories.database]
label = "BASE DE DATOS"
[categories.temp]
label = "TEMPORAL"
[categories.config]
label = "CONFIG"
[extensions]
cfg = "config"
[paths]
"/a/**" = "database"
"/a/b/**" = "temp"
"/c/**" = "database"
"/d/**" = { category = "temp", first = true }
"#;

fn custom(overrides: &str) -> Catalog {
    Catalog::from_toml(BASE, overrides).unwrap()
}

fn kind_of(c: &Catalog, p: &str) -> String {
    c.classify_path(Path::new(p), None, false, None).category
}

#[test]
fn more_specific_rule_wins_and_overrides_win_over_generated() {
    let c = custom("schema_version = 1\n");
    assert_eq!(kind_of(&c, "/a/x/f"), "database");
    // La más específica gana entre reglas del mismo origen.
    assert_eq!(kind_of(&c, "/a/b/f"), "temp");
    // Mismo patrón en las correcciones: sustituye.
    let c = custom("schema_version = 1\n[paths]\n\"/c/**\" = \"temp\"\n");
    assert_eq!(kind_of(&c, "/c/f"), "temp");
    // Patrón distinto en las correcciones: gana aunque sea menos específico.
    let c =
        custom("schema_version = 1\n[paths]\n\"/a/**\" = \"config\"\n\"/**/b/**\" = \"config\"\n");
    assert_eq!(kind_of(&c, "/a/b/f"), "config");
}

#[test]
fn first_rule_beats_extension_but_plain_rule_does_not() {
    let c = custom("schema_version = 1\n");
    assert_eq!(kind_of(&c, "/d/x.cfg"), "temp");
    assert_eq!(kind_of(&c, "/a/x.cfg"), "config");
}

#[test]
fn invalid_paths_section_is_rejected_at_load() {
    for bad in [
        "schema_version = 1\n[paths]\n\"rel/x\" = \"temp\"\n",
        "schema_version = 1\n[paths]\n\"/a/**\" = { category = \"temp\", nope = 1 }\n",
    ] {
        assert!(Catalog::from_toml(BASE, bad).is_err(), "{bad}");
    }
}
