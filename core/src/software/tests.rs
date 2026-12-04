use super::plist;
use super::*;
use crate::contract::{ItemStatus, Mode};
use crate::error::Error;
use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::{Path, PathBuf};

const ID: &str = "com.acme.foobar";
const NO_CANCEL: &dyn Fn() -> Option<i32> = &|| None;

/// Árbol falso: `<tmp>/home/Library/...`, `<tmp>/Applications`, Papelera, Caskroom y recibos.
struct Fx {
    root: PathBuf,
    loc: Locations,
}

impl Fx {
    fn new(tag: &str) -> Fx {
        let root = std::env::temp_dir().join(format!("crewdeck-sw-{}-{tag}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let home = root.join("home");
        let loc = Locations {
            app_roots: vec![root.join("Applications"), home.join("Applications")],
            caskrooms: vec![root.join("Caskroom")],
            receipts: root.join("receipts"),
            trash: root.join("trash"),
            home,
        };
        for d in [
            &loc.library(),
            &loc.app_roots[0],
            &loc.receipts,
            &loc.caskrooms[0],
        ] {
            fs::create_dir_all(d).unwrap();
        }
        Fx { root, loc }
    }

    fn lib(&self, rel: &str) -> PathBuf {
        self.loc.library().join(rel)
    }

    fn file(&self, p: &Path, bytes: usize) {
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, vec![b'x'; bytes]).unwrap();
    }

    fn dir_with(&self, p: &Path, bytes: usize) {
        self.file(&p.join("data"), bytes);
    }

    fn app(&self, stem: &str, id: &str, name: &str) -> PathBuf {
        let app = self.loc.app_roots[0].join(format!("{stem}.app"));
        let plist = format!(
            "<?xml version=\"1.0\"?>\n<plist version=\"1.0\"><dict>\n<key>CFBundleIdentifier</key>\n<string>{id}</string>\n<key>CFBundleName</key><string>{name}</string>\n</dict></plist>\n"
        );
        fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
        fs::write(app.join("Contents/Info.plist"), plist).unwrap();
        fs::write(app.join("Contents/MacOS/bin"), vec![b'b'; 1000]).unwrap();
        app
    }

    /// Restos exactos, probables, compartidos y ruido, con tamaños distintos.
    fn populate(&self) {
        for rel in [
            "Containers/com.acme.foobar",
            "Containers/com.acme.foobar.Widget",
            "Caches/com.acme.foobar",
            "Caches/com.acme.foobar.ShipIt",
            "Application Support/com.acme.foobar",
            "Saved Application State/com.acme.foobar.savedState",
            "HTTPStorages/com.acme.foobar",
            "WebKit/com.acme.foobar",
            "Logs/com.acme.foobar",
            "Group Containers/ABCDE.com.acme.foobar",
            "Application Support/Foo Bar",
            "Caches/Foo Bar",
            "Logs/Foo Bar",
            "Application Support/Acme",
            "Application Support/Other",
            "Containers/com.acme.foobarbaz",
            "Containers/com.acme.foobar2",
            "Application Support/com.apple.foo",
        ] {
            self.dir_with(&self.lib(rel), 10);
        }
        for rel in [
            "Preferences/com.acme.foobar.plist",
            "Preferences/ByHost/com.acme.foobar.ABC123.plist",
            "Preferences/ByHost/Foo Bar.XYZ.plist",
            "LaunchAgents/com.acme.foobar.helper.plist",
            "Preferences/com.apple.finder.plist",
            "Preferences/com.acme.other.plist",
        ] {
            self.file(&self.lib(rel), 5);
        }
    }

    fn leftovers(&self, app: &Path) -> LeftoversReport {
        let a = resolve_app(&self.loc, app.to_str().unwrap()).unwrap();
        leftovers(&self.loc, &a).unwrap()
    }

    fn uninstall(
        &self,
        app: &Path,
        items: &[PathBuf],
        apply: bool,
    ) -> Result<UninstallReport, Error> {
        uninstall(
            &self.loc,
            app.to_str().unwrap(),
            items,
            apply,
            apply.then_some(CONFIRM_TEXT),
            NO_CANCEL,
        )
    }
}

impl Drop for Fx {
    fn drop(&mut self) {
        // Deja todo escribible para poder borrar los casos de permisos.
        let _ = Command::new("chmod")
            .args(["-R", "u+rwx"])
            .arg(&self.root)
            .status();
        let _ = fs::remove_dir_all(&self.root);
    }
}

use std::process::Command;

fn is_root() -> bool {
    crate::error::current_euid() == 0
}

fn paths(r: &LeftoversReport, c: Confidence) -> Vec<String> {
    r.leftovers
        .iter()
        .filter(|l| l.confidence == c)
        .map(|l| l.path.rsplit("Library/").next().unwrap().to_string())
        .collect()
}

#[test]
fn classifies_exact_probable_and_shared() {
    let fx = Fx::new("classify");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let r = fx.leftovers(&app);

    assert_eq!(r.app.bundle_id, ID);
    assert_eq!(r.app.name, "Foo Bar");
    assert_eq!(
        r.app.size_bytes,
        1000 + fs::metadata(app.join("Contents/Info.plist")).unwrap().len()
    );
    assert!(!r.app.running);

    let mut exact = paths(&r, Confidence::Exacta);
    exact.sort();
    assert_eq!(
        exact,
        [
            "Application Support/com.acme.foobar",
            "Caches/com.acme.foobar",
            "Caches/com.acme.foobar.ShipIt",
            "Containers/com.acme.foobar",
            "Containers/com.acme.foobar.Widget",
            "Group Containers/ABCDE.com.acme.foobar",
            "HTTPStorages/com.acme.foobar",
            "LaunchAgents/com.acme.foobar.helper.plist",
            "Logs/com.acme.foobar",
            "Preferences/ByHost/com.acme.foobar.ABC123.plist",
            "Preferences/com.acme.foobar.plist",
            "Saved Application State/com.acme.foobar.savedState",
            "WebKit/com.acme.foobar",
        ]
    );
    let mut probable = paths(&r, Confidence::Probable);
    probable.sort();
    assert_eq!(
        probable,
        [
            "Application Support/Foo Bar",
            "Caches/Foo Bar",
            "Logs/Foo Bar",
            "Preferences/ByHost/Foo Bar.XYZ.plist",
        ]
    );
    assert_eq!(
        paths(&r, Confidence::Compartido),
        ["Application Support/Acme"]
    );
    // Ni ruido (otro id, prefijo sin punto) ni com.apple.*.
    assert_eq!(r.leftovers.len(), 13 + 4 + 1);
    // Tamaños reales: carpeta de 10 bytes y plist de 5.
    let size = |s: &str| {
        r.leftovers
            .iter()
            .find(|l| l.path.ends_with(s))
            .unwrap()
            .size_bytes
    };
    assert_eq!(size("Containers/com.acme.foobar"), 10);
    assert_eq!(size("Preferences/com.acme.foobar.plist"), 5);
}

#[test]
fn shared_is_never_preselected_and_sums_exclude_it() {
    let fx = Fx::new("shared");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let r = fx.leftovers(&app);
    for l in &r.leftovers {
        assert_eq!(
            l.preselected,
            l.confidence != Confidence::Compartido,
            "{}",
            l.path
        );
    }
    let sum: u64 = r
        .leftovers
        .iter()
        .filter(|l| l.preselected)
        .map(|l| l.size_bytes)
        .sum();
    assert_eq!(r.preselected_bytes, sum);
    assert!(r.leftovers.last().unwrap().confidence == Confidence::Compartido);
}

#[test]
fn name_beats_vendor_when_both_match() {
    let fx = Fx::new("vendor");
    let app = fx.app("Spotify", "com.spotify.client", "Spotify");
    fx.dir_with(&fx.lib("Application Support/Spotify"), 3);
    let r = fx.leftovers(&app);
    assert_eq!(
        paths(&r, Confidence::Probable),
        ["Application Support/Spotify"]
    );
    assert!(paths(&r, Confidence::Compartido).is_empty());
}

#[test]
fn case_insensitive_names_like_apfs() {
    let fx = Fx::new("case");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.dir_with(&fx.lib("Containers/COM.Acme.FooBar"), 1);
    fx.dir_with(&fx.lib("Application Support/foo bar"), 1);
    let r = fx.leftovers(&app);
    assert_eq!(r.leftovers.len(), 2);
}

#[test]
fn resolves_by_bundle_id_and_rejects_unknown() {
    let fx = Fx::new("byid");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    let a = resolve_app(&fx.loc, "COM.acme.FooBar").unwrap();
    assert_eq!(a.path, app);
    assert!(matches!(
        resolve_app(&fx.loc, "com.nobody.here"),
        Err(Error::AppNotFound(_))
    ));
    assert!(matches!(
        resolve_app(&fx.loc, "/Applications/Nope.app"),
        Err(Error::AppNotFound(_)) | Err(Error::AppProtected(_))
    ));
}

#[test]
fn apple_and_system_and_foreign_apps_are_protected() {
    let fx = Fx::new("protected");
    let apple = fx.app("Safari", "com.apple.Safari", "Safari");
    assert!(matches!(
        resolve_app(&fx.loc, apple.to_str().unwrap()),
        Err(Error::AppProtected(_))
    ));
    assert!(matches!(
        resolve_app(&fx.loc, "com.apple.Safari"),
        Err(Error::AppProtected(_))
    ));
    assert!(matches!(
        resolve_app(&fx.loc, "/System/Applications/Calculator.app"),
        Err(Error::AppProtected(_)) | Err(Error::AppNotFound(_))
    ));
    // Un .app válido pero fuera de las carpetas de apps.
    let outside = fx.root.join("elsewhere/Evil.app");
    fs::create_dir_all(outside.join("Contents")).unwrap();
    fs::copy(
        apple.join("Contents/Info.plist"),
        outside.join("Contents/Info.plist"),
    )
    .unwrap();
    assert!(matches!(
        resolve_app(&fx.loc, outside.to_str().unwrap()),
        Err(Error::AppProtected(_))
    ));
    // Enlace .app dentro de /Applications hacia otro sitio.
    let link = fx.loc.app_roots[0].join("Link.app");
    symlink(&outside, &link).unwrap();
    assert!(matches!(
        resolve_app(&fx.loc, link.to_str().unwrap()),
        Err(Error::AppProtected(_))
    ));
    // Relativa y no .app.
    assert!(matches!(
        resolve_app(&fx.loc, "x/Foo.app"),
        Err(Error::Usage(_))
    ));
    assert!(matches!(
        resolve_app(&fx.loc, fx.root.join("Applications").to_str().unwrap()),
        Err(Error::Usage(_))
    ));
}

#[test]
fn bundle_without_identifier_or_with_bad_id_is_usage() {
    let fx = Fx::new("badid");
    let app = fx.app("NoId", "x", "NoId");
    assert!(matches!(
        resolve_app(&fx.loc, app.to_str().unwrap()),
        Err(Error::Usage(_))
    ));
    fs::write(
        app.join("Contents/Info.plist"),
        "<plist><dict></dict></plist>",
    )
    .unwrap();
    assert!(matches!(
        resolve_app(&fx.loc, app.to_str().unwrap()),
        Err(Error::Usage(_))
    ));
}

#[test]
fn symlinks_leaving_library_are_excluded_but_inner_ones_are_listed() {
    let fx = Fx::new("links");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    let secret = fx.root.join("secret");
    fx.dir_with(&secret, 50);
    fs::create_dir_all(fx.lib("Containers")).unwrap();
    symlink(&secret, fx.lib("Containers/com.acme.foobar")).unwrap();
    let inner = fx.lib("Other/real");
    fx.dir_with(&inner, 1);
    fs::create_dir_all(fx.lib("Caches")).unwrap();
    symlink(&inner, fx.lib("Caches/com.acme.foobar")).unwrap();
    let r = fx.leftovers(&app);
    assert_eq!(paths(&r, Confidence::Exacta), ["Caches/com.acme.foobar"]);
    assert_eq!(r.excluded.len(), 1);
    assert!(r.excluded[0].path.ends_with("Containers/com.acme.foobar"));
    // El enlace no se sigue al medir.
    assert_eq!(
        r.leftovers[0].size_bytes,
        fs::symlink_metadata(fx.lib("Caches/com.acme.foobar"))
            .unwrap()
            .len()
    );
}

#[test]
fn library_subfolder_that_is_a_link_out_is_excluded() {
    let fx = Fx::new("dirlink");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    let elsewhere = fx.root.join("elsewhere");
    fx.dir_with(&elsewhere.join("com.acme.foobar"), 1);
    symlink(&elsewhere, fx.lib("Caches")).unwrap();
    let r = fx.leftovers(&app);
    assert!(r.leftovers.is_empty());
    assert_eq!(r.excluded.len(), 1);
}

#[test]
fn unreadable_folder_is_reported_not_hidden() {
    if is_root() {
        return;
    }
    let fx = Fx::new("unreadable");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.dir_with(&fx.lib("Containers/com.acme.foobar"), 1);
    fs::set_permissions(fx.lib("Containers"), fs::Permissions::from_mode(0o000)).unwrap();
    let r = fx.leftovers(&app);
    assert!(r.leftovers.is_empty());
    assert!(r.excluded[0].reason.contains("Acceso total al disco"));
}

#[test]
fn reports_cask_and_receipts_without_touching_them() {
    let fx = Fx::new("cask");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.file(&fx.loc.caskrooms[0].join("foo-bar/1.2/Foo Bar.app/x"), 1);
    fx.file(&fx.loc.caskrooms[0].join("other/1.0/Other.app/x"), 1);
    fx.file(&fx.loc.receipts.join("com.acme.foobar.pkg.plist"), 1);
    fx.file(&fx.loc.receipts.join("com.acme.foobar.pkg.bom"), 1);
    fx.file(&fx.loc.receipts.join("com.zzz.other.plist"), 1);
    let r = fx.leftovers(&app);
    let c = r.homebrew_cask.unwrap();
    assert_eq!(c.token, "foo-bar");
    assert_eq!(c.uninstall_command, "brew uninstall --cask foo-bar");
    assert_eq!(r.receipts.len(), 1);
    assert_eq!(r.receipts[0].id, "com.acme.foobar.pkg");
    assert!(fx.loc.caskrooms[0].join("foo-bar").exists());
}

#[test]
fn preview_changes_nothing_and_apply_needs_the_confirm_text() {
    let fx = Fx::new("preview");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let item = fx.lib("Caches/com.acme.foobar");
    let r = fx
        .uninstall(&app, std::slice::from_ref(&item), false)
        .unwrap();
    assert_eq!(r.mode, Mode::Preview);
    assert_eq!(r.items.len(), 2);
    assert!(r.items.iter().all(|i| i.status == ItemStatus::Pending));
    assert_eq!(r.freed_bytes, 0);
    assert!(app.exists() && item.exists() && !fx.loc.trash.exists());
    for bad in [None, Some("si"), Some("desinstalar")] {
        let e = uninstall(
            &fx.loc,
            app.to_str().unwrap(),
            std::slice::from_ref(&item),
            true,
            bad,
            NO_CANCEL,
        );
        assert!(matches!(e, Err(Error::Usage(_))), "{bad:?}");
    }
    assert!(app.exists() && item.exists());
}

#[test]
fn apply_moves_app_first_then_items_into_the_trash() {
    let fx = Fx::new("apply");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let items = [
        fx.lib("Caches/com.acme.foobar"),
        fx.lib("Preferences/com.acme.foobar.plist"),
        fx.lib("Application Support/Acme"),
    ];
    let r = fx.uninstall(&app, &items, true).unwrap();
    assert_eq!(r.mode, Mode::Applied);
    assert_eq!(r.items[0].role, Role::App);
    assert_eq!(r.items.len(), 4);
    assert!(
        r.items.iter().all(|i| i.status == ItemStatus::Done),
        "{r:?}"
    );
    assert_eq!(
        r.freed_bytes,
        r.items.iter().map(|i| i.size_bytes.unwrap()).sum::<u64>()
    );
    for i in &r.items {
        assert!(!Path::new(&i.path).exists(), "{}", i.path);
        let t = PathBuf::from(i.trash_path.as_ref().unwrap());
        assert!(t.starts_with(&fx.loc.trash) && t.exists());
    }
    // Lo que no se pidió sigue ahí (también lo exacto no elegido).
    assert!(fx.lib("Containers/com.acme.foobar").exists());
    assert!(fx.lib("Application Support/Other").exists());
    // Reversible: el contenido está intacto en la Papelera.
    let moved = PathBuf::from(r.items[1].trash_path.as_ref().unwrap());
    assert_eq!(fs::read(moved.join("data")).unwrap().len(), 10);
}

#[test]
fn paths_outside_the_candidate_list_are_rejected_before_moving_anything() {
    let fx = Fx::new("reject");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let victim = fx.root.join("Documents/precious.txt");
    fx.file(&victim, 3);
    let ok = fx.lib("Caches/com.acme.foobar");
    for bad in [
        victim.clone(),
        fx.lib("Application Support/Other"),
        fx.lib("Containers/com.acme.foobarbaz"),
        fx.lib("Preferences/com.apple.finder.plist"),
        fx.loc.library(),
        PathBuf::from("/etc/hosts"),
        PathBuf::from("/usr"),
    ] {
        let e = fx
            .uninstall(&app, &[ok.clone(), bad.clone()], true)
            .unwrap_err();
        assert!(matches!(e, Error::Usage(_)), "{bad:?}: {e:?}");
    }
    for bad in ["relativa/x", "/a/../etc/hosts"] {
        let e = fx.uninstall(&app, &[PathBuf::from(bad)], true).unwrap_err();
        assert!(matches!(e, Error::Usage(_)), "{bad}");
    }
    assert!(app.exists() && ok.exists() && victim.exists() && !fx.loc.trash.exists());
}

#[test]
fn a_symlink_swapped_in_after_the_listing_cannot_drag_its_target() {
    let fx = Fx::new("swap");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    let secret = fx.root.join("secret");
    fx.dir_with(&secret, 9);
    fs::create_dir_all(fx.lib("Containers")).unwrap();
    let link = fx.lib("Containers/com.acme.foobar");
    symlink(&secret, &link).unwrap();
    // Apuntar a una ruta que `leftovers` excluyó equivale a pedir una ruta fuera de la lista.
    let e = fx
        .uninstall(&app, std::slice::from_ref(&link), true)
        .unwrap_err();
    assert!(matches!(e, Error::Usage(_)));
    assert!(secret.join("data").exists() && fs::symlink_metadata(&link).is_ok());
}

#[test]
fn an_inner_symlink_moves_itself_not_its_target() {
    let fx = Fx::new("innerlink");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    let real = fx.lib("Other/real");
    fx.dir_with(&real, 4);
    fs::create_dir_all(fx.lib("Caches")).unwrap();
    let link = fx.lib("Caches/com.acme.foobar");
    symlink(&real, &link).unwrap();
    let r = fx
        .uninstall(&app, std::slice::from_ref(&link), true)
        .unwrap();
    assert_eq!(r.items[1].status, ItemStatus::Done);
    assert!(real.join("data").exists());
    assert!(fs::symlink_metadata(&link).is_err());
}

#[test]
fn running_app_is_never_touched() {
    let fx = Fx::new("running");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let script = app.join("Contents/MacOS/run");
    fs::write(&script, "sleep 30\n").unwrap();
    let mut child = Command::new("sh").arg(&script).spawn().unwrap();
    std::thread::sleep(std::time::Duration::from_millis(300));
    let r = fx.leftovers(&app);
    assert!(r.app.running);
    let e = fx
        .uninstall(&app, &[fx.lib("Caches/com.acme.foobar")], true)
        .unwrap_err();
    assert!(matches!(e, Error::AppRunning(_)), "{e:?}");
    // La vista previa sí funciona y avisa.
    assert!(fx.uninstall(&app, &[], false).unwrap().app.running);
    let _ = child.kill();
    let _ = child.wait();
    assert!(app.exists() && fx.lib("Caches/com.acme.foobar").exists() && !fx.loc.trash.exists());
    assert!(!fx.leftovers(&app).app.running);
}

#[test]
fn app_that_needs_privileges_stops_before_the_leftovers() {
    if is_root() {
        return;
    }
    let fx = Fx::new("privs");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    fs::set_permissions(&fx.loc.app_roots[0], fs::Permissions::from_mode(0o555)).unwrap();
    let item = fx.lib("Caches/com.acme.foobar");
    let e = fx
        .uninstall(&app, std::slice::from_ref(&item), true)
        .unwrap_err();
    assert!(matches!(e, Error::NeedsPrivileges(_)), "{e:?}");
    assert_eq!(e.exit_code(), 3);
    assert!(app.exists() && item.exists());
}

#[test]
fn a_failing_leftover_does_not_stop_the_rest() {
    if is_root() {
        return;
    }
    let fx = Fx::new("partial");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let blocked = fx.lib("Logs/com.acme.foobar");
    let ok = fx.lib("Caches/com.acme.foobar");
    let later = fx.lib("WebKit/com.acme.foobar");
    fs::set_permissions(fx.lib("Logs"), fs::Permissions::from_mode(0o555)).unwrap();
    let r = fx
        .uninstall(&app, &[ok.clone(), blocked.clone(), later.clone()], true)
        .unwrap();
    let st = |p: &Path| r.items.iter().find(|i| Path::new(&i.path) == p).unwrap();
    assert_eq!(st(&app).status, ItemStatus::Done);
    assert_eq!(st(&ok).status, ItemStatus::Done);
    assert_eq!(st(&blocked).status, ItemStatus::Failed);
    assert!(st(&blocked)
        .detail
        .as_ref()
        .unwrap()
        .contains("sin permiso"));
    assert!(st(&blocked).trash_path.is_none());
    assert_eq!(st(&later).status, ItemStatus::Done);
    assert_eq!(r.exit_code(), 1);
    assert!(blocked.exists());
    assert_eq!(
        r.freed_bytes,
        r.items
            .iter()
            .filter(|i| i.status == ItemStatus::Done)
            .map(|i| i.size_bytes.unwrap())
            .sum::<u64>()
    );
}

#[test]
fn rerun_is_idempotent_and_vanished_items_are_skipped() {
    let fx = Fx::new("idem");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let a = fx.lib("Caches/com.acme.foobar");
    let b = fx.lib("WebKit/com.acme.foobar");
    // Un ítem que desapareció entre la vista previa y el apply.
    fs::remove_dir_all(&b).unwrap();
    let r = fx
        .uninstall(&app, &[a.clone(), b.clone(), a.clone()], true)
        .unwrap();
    let by = |p: &Path| r.items.iter().filter(|i| Path::new(&i.path) == p).count();
    assert_eq!(by(&a), 1, "duplicados colapsados");
    let gone = r.items.iter().find(|i| Path::new(&i.path) == b).unwrap();
    assert_eq!(gone.status, ItemStatus::Skipped);
    assert_eq!(r.exit_code(), 0);
    let before: Vec<_> = fs::read_dir(&fx.loc.trash)
        .unwrap()
        .flatten()
        .map(|e| e.file_name())
        .collect();
    // Segunda vez: la app ya no está; no se toca nada más.
    let e = fx.uninstall(&app, &[a, b], true).unwrap_err();
    assert!(matches!(e, Error::AppNotFound(_)));
    let after: Vec<_> = fs::read_dir(&fx.loc.trash)
        .unwrap()
        .flatten()
        .map(|e| e.file_name())
        .collect();
    assert_eq!(before.len(), after.len());
}

#[test]
fn cancellation_stops_between_items_keeping_what_was_moved() {
    let fx = Fx::new("cancel");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let a = fx.lib("Caches/com.acme.foobar");
    let b = fx.lib("WebKit/com.acme.foobar");
    let calls = std::cell::Cell::new(0);
    let cancel = || {
        calls.set(calls.get() + 1);
        (calls.get() > 2).then_some(143)
    };
    let e = uninstall(
        &fx.loc,
        app.to_str().unwrap(),
        &[a.clone(), b.clone()],
        true,
        Some(CONFIRM_TEXT),
        &cancel,
    )
    .unwrap_err();
    assert_eq!(e, Error::Cancelled(143));
    assert_eq!(e.exit_code(), 143);
    assert!(!app.exists() && !a.exists() && b.exists());
}

#[test]
fn trash_never_overwrites_an_existing_name() {
    let fx = Fx::new("collide");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.dir_with(&fx.loc.trash.join("Foo Bar.app"), 1);
    let r = fx.uninstall(&app, &[], true).unwrap();
    let t = r.items[0].trash_path.clone().unwrap();
    assert!(t.ends_with("Foo Bar 2.app"), "{t}");
    assert!(fx.loc.trash.join("Foo Bar.app/data").exists());
}

#[test]
fn trash_errors_are_classified() {
    let fx = Fx::new("moveerr");
    let missing = fx.root.join("nada");
    assert!(matches!(
        trash::move_to_trash(&missing, &fx.loc.trash),
        Err(trash::MoveError::Missing)
    ));
    assert!(trash::MoveError::OtherVolume
        .reason()
        .contains("otro volumen"));
}

#[test]
fn plist_reads_xml_with_entities_and_ignores_nested_lookalikes() {
    let xml = "<dict><key>CFBundleIdentifier</key>\n  <string>com.a.b</string>\
               <key>CFBundleName</key><string>A &amp; B</string>\
               <key>CFBundleDisplayName</key><string>a &amp; b</string></dict>";
    let i = plist::parse_xml(xml);
    assert_eq!(i.bundle_id.as_deref(), Some("com.a.b"));
    assert_eq!(i.names, ["A & B"], "sin repetidos aunque cambie la caja");
    let none = plist::parse_xml("<dict><key>CFBundleIdentifier</key><true/></dict>");
    assert_eq!(none.bundle_id, None);
    assert!(plist::read(Path::new("/nonexistent.app")).is_err());
}

#[test]
fn json_shape_is_stable() {
    let fx = Fx::new("json");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.populate();
    let v = serde_json::to_value(fx.leftovers(&app)).unwrap();
    assert_eq!(v["app"]["bundle_id"], ID);
    assert_eq!(v["leftovers"][0]["confidence"], "exacta");
    assert_eq!(
        v["leftovers"].as_array().unwrap().last().unwrap()["confidence"],
        "compartido"
    );
    assert!(v["homebrew_cask"].is_null());
    let u = serde_json::to_value(fx.uninstall(&app, &[], false).unwrap()).unwrap();
    assert_eq!(u["mode"], "preview");
    assert_eq!(u["items"][0]["role"], "app");
    assert_eq!(u["items"][0]["status"], "pending");
}

#[test]
fn sigterm_and_sigint_become_exit_codes_143_and_130() {
    assert_eq!(cancel_requested(), None);
    install_cancel_handlers();
    // SAFETY: raise entrega la señal a este hilo; el manejador solo hace un store atómico.
    unsafe { libc::raise(libc::SIGTERM) };
    assert_eq!(cancel_requested(), Some(143));
    unsafe { libc::raise(libc::SIGINT) };
    assert_eq!(cancel_requested(), Some(130));
}

#[test]
fn vendor_folder_children_are_shared_unless_named_exactly_like_the_app() {
    let fx = Fx::new("vendorkids");
    let app = fx.app(
        "Android Studio",
        "com.google.android.studio",
        "Android Studio",
    );
    fx.dir_with(&fx.lib("Application Support/Google/AndroidStudio2024.1"), 8);
    fx.dir_with(&fx.lib("Application Support/Google/Android Studio"), 8);
    fx.dir_with(&fx.lib("Application Support/Google/Chrome"), 8);
    fx.dir_with(&fx.lib("Caches/Google/AndroidStudio2024.1"), 2);
    let r = fx.leftovers(&app);
    // Solo el nombre completo (sin espacios) es probable; el prefijo con versión, compartido.
    assert_eq!(
        paths(&r, Confidence::Probable),
        ["Application Support/Google/Android Studio"]
    );
    let mut shared = paths(&r, Confidence::Compartido);
    shared.sort();
    assert_eq!(
        shared,
        [
            "Application Support/Google",
            "Application Support/Google/AndroidStudio2024.1",
            "Caches/Google",
            "Caches/Google/AndroidStudio2024.1",
        ]
    );
    for l in &r.leftovers {
        assert_eq!(
            l.preselected,
            l.confidence != Confidence::Compartido,
            "{}",
            l.path
        );
    }
    // Chrome sigue dentro de la carpeta compartida, nunca ofrecido por separado.
    assert!(r
        .leftovers
        .iter()
        .all(|l| !l.path.ends_with("Google/Chrome")));
}

fn found(r: &LeftoversReport) -> Vec<String> {
    let mut v: Vec<String> = r
        .leftovers
        .iter()
        .map(|l| l.path.rsplit("Library/").next().unwrap().to_string())
        .collect();
    v.sort();
    v
}

#[test]
fn ids_that_merely_start_like_the_app_are_not_its_leftovers() {
    let fx = Fx::new("boundary");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    for rel in [
        "Containers/com.acme.foobar2",
        "Containers/com.acme.foobarx.Widget",
        "Containers/com.acme.foobar-pro",
        "Caches/com.acme.foobar_pro",
        "Group Containers/ABCDE.com.acme.foobar2",
        "Group Containers/group.com.acme.foobarx",
        "Group Containers/ABCDE.com.acme.foobar-pro",
        "Group Containers/XYZ.QRS.com.acme.foobar",
        "Group Containers/xcom.acme.foobar",
        "Application Scripts/com.acme.foobar2",
        "HTTPStorages/com.acme.foobar-pro",
    ] {
        fx.dir_with(&fx.lib(rel), 1);
    }
    for rel in [
        "LaunchAgents/com.acme.foobar2.plist",
        "LaunchAgents/com.acme.foobarx.helper.plist",
        "LaunchAgents/com.acme.foobar-pro.plist",
        "LaunchAgents/com.acme.foobar..plist",
        "Preferences/com.acme.foobar2.plist",
        "Preferences/ByHost/com.acme.foobar2.ABC.plist",
    ] {
        fx.file(&fx.lib(rel), 1);
    }
    // Y lo que sí es suyo, con la frontera bien puesta.
    for rel in [
        "Group Containers/group.com.acme.foobar",
        "Group Containers/ABCDE.com.acme.foobar.shared",
        "Group Containers/com.acme.foobar",
    ] {
        fx.dir_with(&fx.lib(rel), 1);
    }
    for rel in [
        "LaunchAgents/com.acme.foobar.plist",
        "LaunchAgents/com.acme.foobar.helper.plist",
    ] {
        fx.file(&fx.lib(rel), 1);
    }
    let r = fx.leftovers(&app);
    assert_eq!(
        found(&r),
        [
            "Group Containers/ABCDE.com.acme.foobar.shared",
            "Group Containers/com.acme.foobar",
            "Group Containers/group.com.acme.foobar",
            "LaunchAgents/com.acme.foobar.helper.plist",
            "LaunchAgents/com.acme.foobar.plist",
        ]
    );
    assert!(r
        .leftovers
        .iter()
        .all(|l| l.confidence == Confidence::Exacta && l.preselected));
}

#[test]
fn ids_with_hyphens_and_dots_keep_their_boundary() {
    let fx = Fx::new("hyphen");
    let app = fx.app("Foo Bar Pro", "com.acme.foo-bar", "Foo Bar Pro");
    for rel in [
        "Containers/com.acme.foo",
        "Containers/com.acme.foo-bar2",
        "Containers/com.acme.foo-bar-pro",
        "Containers/com.acme.foo.bar",
        "Containers/com.acme.foo-bar.Widget",
        "Containers/com.acme.foo-bar",
    ] {
        fx.dir_with(&fx.lib(rel), 1);
    }
    let r = fx.leftovers(&app);
    assert_eq!(
        found(&r),
        [
            "Containers/com.acme.foo-bar",
            "Containers/com.acme.foo-bar.Widget"
        ]
    );
    // El id corto no arrastra al largo: «foo-bar» no es «foo».
    let short = fx.app("Foo", "com.acme.foo", "Foo");
    let r = fx.leftovers(&short);
    assert_eq!(
        found(&r),
        ["Containers/com.acme.foo", "Containers/com.acme.foo.bar"]
    );
}

/// Propiedad: para cualquier carácter pegado al id (alfanumérico, `-`, `_`), delante o detrás,
/// ninguna regla de ninguna carpeta lo toma por resto; y `.componente` sí.
#[test]
fn neighbour_ids_never_match_for_any_glued_character() {
    let glued: Vec<char> = ('a'..='z')
        .chain('A'..='Z')
        .chain('0'..='9')
        .chain(['-', '_'])
        .collect();
    for id in ["com.acme.foobar", "com.foo.bar", "io.x.y-z", "com.acme.a"] {
        let fx = Fx::new(&format!("prop-{}", id.replace('.', "")));
        let app = fx.app("Zq Unrelated", id, "Zq Unrelated");
        let mut own = Vec::new();
        for c in &glued {
            for name in [
                format!("{id}{c}"),
                format!("{id}{c}x.helper"),
                format!("{c}{id}"),
            ] {
                for dir in [
                    "Containers",
                    "Caches",
                    "Logs",
                    "HTTPStorages",
                    "Application Scripts",
                ] {
                    fx.dir_with(&fx.lib(&format!("{dir}/{name}")), 1);
                }
                fx.dir_with(&fx.lib(&format!("Group Containers/TEAM1.{name}")), 1);
                fx.dir_with(&fx.lib(&format!("Group Containers/group.{name}")), 1);
                for dir in ["Preferences", "LaunchAgents", "Preferences/ByHost"] {
                    fx.file(&fx.lib(&format!("{dir}/{name}.plist")), 1);
                }
                fx.dir_with(
                    &fx.lib(&format!("Saved Application State/{name}.savedState")),
                    1,
                );
            }
        }
        for rel in [
            format!("Containers/{id}.ext"),
            format!("Group Containers/TEAM1.{id}.shared"),
            format!("LaunchAgents/{id}.helper.plist"),
        ] {
            fx.dir_with(&fx.lib(&rel), 1);
            own.push(rel);
        }
        own.sort();
        let r = fx.leftovers(&app);
        assert_eq!(found(&r), own, "id {id}");
    }
}

#[test]
fn generic_names_are_shared_and_never_preselected() {
    let fx = Fx::new("generic");
    // La app se llama «Helper» (y «Music» de nombre visible): ninguno identifica nada.
    let app = fx.app("Helper", "com.acme.helperapp", "Music");
    for rel in [
        "Application Support/Helper",
        "Caches/Music",
        "Logs/helper",
        "Application Support/com.acme.helperapp",
    ] {
        fx.dir_with(&fx.lib(rel), 1);
    }
    fx.file(&fx.lib("Preferences/ByHost/Music.ABC123.plist"), 1);
    let r = fx.leftovers(&app);
    assert_eq!(
        paths(&r, Confidence::Exacta),
        ["Application Support/com.acme.helperapp"]
    );
    let mut shared = paths(&r, Confidence::Compartido);
    shared.sort();
    assert_eq!(
        shared,
        [
            "Application Support/Helper",
            "Caches/Music",
            "Logs/helper",
            "Preferences/ByHost/Music.ABC123.plist",
        ]
    );
    assert!(paths(&r, Confidence::Probable).is_empty());
    assert!(r
        .leftovers
        .iter()
        .filter(|l| l.confidence == Confidence::Compartido)
        .all(|l| !l.preselected));
}

#[test]
fn byhost_name_match_needs_the_full_name_and_one_component() {
    let fx = Fx::new("byhost");
    let app = fx.app("Foo Bar", ID, "Foo Bar");
    fx.file(&fx.lib("Preferences/ByHost/Foo Bar.XYZ.plist"), 1);
    fx.file(&fx.lib("Preferences/ByHost/Foo Bar.a.b.plist"), 1);
    fx.file(&fx.lib("Preferences/ByHost/Foo Barista.XYZ.plist"), 1);
    let r = fx.leftovers(&app);
    assert_eq!(found(&r), ["Preferences/ByHost/Foo Bar.XYZ.plist"]);
    assert_eq!(r.leftovers[0].confidence, Confidence::Probable);
}

#[test]
fn generic_names_list_is_loaded_from_the_data_file() {
    let names = leftovers::generic_names_for_tests();
    for n in ["helper", "music", "mail"] {
        assert!(names.contains(n), "{n}");
    }
    assert!(!names.contains("spotify"));
}
