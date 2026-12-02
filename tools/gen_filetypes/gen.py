#!/usr/bin/env python3
"""Genera core/data/filetypes.toml (clasificador de ficheros de Crewdeck).

Corre en Docker (`tools/gen_filetypes/run.sh`): descarga GitHub Linguist y
shared-mime-info en las versiones fijadas de `sources.lock.json`, comprueba su
SHA-256, los junta con la tabla manual de este fichero y escribe el TOML de
forma determinista (claves ordenadas, sin fechas, sin rutas).

Precedencia por clave: tabla manual (SEED_*) > shared-mime-info con tipo
no-texto > Linguist > shared-mime-info con tipo de texto.
UTI de macOS no entra: ver docs/recon/licencias.md y uti_dump.swift.
"""
import hashlib
import json
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
OUT = HERE.parent.parent / "core" / "data" / "filetypes.toml"
SCHEMA_VERSION = 1

# id -> etiqueta (mayúsculas, <= 16 caracteres). El orden es el del fichero.
CATEGORIES = {
    "image": "IMAGEN",
    "video": "VÍDEO",
    "audio": "AUDIO",
    "document": "DOCUMENTO",
    "book": "LIBRO",
    "code": "CÓDIGO",
    "data": "DATOS",
    "config": "CONFIG",
    "database": "BASE DE DATOS",
    "archive": "COMPRIMIDO",
    "disk_image": "DISCO",
    "installer": "INSTALADOR",
    "app": "APP",
    "executable": "EJECUTABLE",
    "font": "FUENTE",
    "design": "DISEÑO / 3D",
    "vm": "VM",
    "key": "CLAVE / CERT.",
    "mail": "CORREO",
    "log": "LOG",
    "temp": "TEMPORAL / CACHÉ",
    "backup": "COPIA",
    "system": "SISTEMA",
}

# --- Tabla manual: gana siempre. Incluye las ambigüedades fijadas en el plan. ---
SEED_EXT = {
    "image": "jpg jpeg jpe png gif webp heic heif avif jxl svg tif tiff bmp ico icns raw cr2 cr3 crw nef nrw arw dng orf rw2 raf srw pef tga exr hdr pbm pgm ppm pnm dds",
    "video": "mp4 mov mkv avi webm m4v wmv flv mpg mpeg mpe 3gp 3g2 mts m2ts m2v vob ogv f4v asf rm rmvb divx",
    "audio": "mp3 wav flac m4a aac ogg oga opus aiff aif aifc wma mid midi amr caf m4b m4r ape wv mka ac3 dts",
    "document": "pdf doc docx dot dotx xls xlsx xlt xltx ppt pptx pps ppsx pages numbers key odt ods odp odg rtf rtfd txt text md markdown mdx tex rst adoc org pub vsd vsdx wpd xps",
    "book": "epub mobi azw azw3 kfx cbz cbr cb7 cbt fb2 djvu lit",
    "code": "py pyi pyw js mjs cjs ts tsx jsx rs go swift java kt kts c h cc cpp cxx hpp hh hxx m mm cs fs vb rb php pl pm lua sh bash zsh fish ps1 psm1 bat cmd sql html htm xhtml css scss sass less vue svelte astro ipynb r scala dart ex exs erl hs clj cljs lisp el ml zig nim asm s tcl groovy gradle cmake diff patch applescript scpt jl sol proto graphql gql wat",
    "data": "json csv tsv xml yaml yml toml parquet ndjson jsonl json5 geojson avro arrow orc rds rdata mat npy npz hdf5 h5 nc xsd dtd",
    "config": "plist ini conf cfg properties editorconfig env mobileconfig entitlements strings desktop service lock",
    "database": "sqlite sqlite3 sqlitedb db db3 mdb accdb realm mdf ldf frm myd myi ibd dbf",
    "archive": "zip rar 7z tar gz tgz xz bz2 tbz tbz2 txz zst lz lzma lz4 z cab jar war ear whl egg cpio ar xar zipx apkg",
    "disk_image": "dmg iso img sparseimage sparsebundle toast cdr udif",
    "installer": "pkg mpkg deb rpm msi appimage msix xip snap flatpak",
    "app": "app ipa apk aab",
    "executable": "dylib so a o dll exe bin ko elf out wasm pyc pyo class lib kext",
    "font": "ttf otf woff woff2 ttc eot pfb pfm fon dfont",
    "design": "psd psb ai sketch fig stl obj step stp blend dwg dxf indd xd afdesign afphoto 3ds fbx dae usd usdz glb gltf skp c4d max ply iges igs eps 3mf gcode ma mb",
    "vm": "vmdk qcow2 qcow vdi ova ovf vhd vhdx vmx utm pvm hdd",
    "key": "pem p12 pfx crt cer der csr gpg pgp asc kdbx kdb keychain ppk p8 jks keystore",
    "mail": "eml mbox emlx pst ost msg olm mbx",
    "log": "log crash ips diag panic spin hang",
    "temp": "tmp temp cache swp swo part crdownload download partial opdownload",
    "backup": "bak old orig backup bkp bk prev",
}
SEED_COMPOUND = {
    "archive": "tar.gz tar.xz tar.bz2 tar.zst tar.lz tar.lzma tar.z tar.lz4",
}
SEED_NAMES = {
    "code": "Dockerfile Containerfile Makefile GNUmakefile makefile Rakefile Gemfile Podfile Vagrantfile Jenkinsfile Brewfile Procfile CMakeLists.txt Package.swift Fastfile Justfile justfile",
    "config": ".gitignore .gitattributes .gitmodules .gitconfig .editorconfig .npmrc .yarnrc .nvmrc .zshrc .zshenv .zprofile .zlogin .bashrc .bash_profile .bash_logout .profile .vimrc .inputrc .env .eslintrc .prettierrc .dockerignore .tool-versions .ruby-version .python-version .node-version .curlrc .wgetrc .CFUserTextEncoding Cargo.lock go.mod go.sum",
    "document": "README LICENSE LICENCE COPYING NOTICE CHANGELOG CHANGES AUTHORS CONTRIBUTORS CONTRIBUTING INSTALL NEWS TODO",
    "log": ".zsh_history .bash_history .python_history .lesshst .viminfo .node_repl_history",
    "system": ".DS_Store .localized .Spotlight-V100 .fseventsd .Trashes .TemporaryItems .DocumentRevisions-V100 .VolumeIcon.icns .apdisk .com.apple.timemachine.donotpresent .file .hidden Thumbs.db desktop.ini swapfile Icon<CR>",
}

# --- shared-mime-info: tipo MIME -> categoría ---
MIME_EXACT = {
    "application/pdf": "document", "application/postscript": "document", "application/rtf": "document",
    "text/rtf": "document", "application/msword": "document", "text/plain": "document",
    "text/markdown": "document", "text/x-markdown": "document", "text/calendar": "document",
    "text/vcard": "document", "text/x-vcard": "document", "text/x-tex": "document",
    "application/x-tex": "document", "application/x-latex": "document", "application/x-abiword": "document",
    "application/epub+zip": "book", "application/x-mobipocket-ebook": "book", "application/x-fictionbook+xml": "book",
    "application/vnd.amazon.mobi8-ebook": "book", "image/vnd.djvu": "book", "application/x-cbz": "book",
    "application/vnd.comicbook+zip": "book", "application/vnd.comicbook-rar": "book",
    "text/html": "code", "application/xhtml+xml": "code", "text/css": "code", "application/javascript": "code",
    "text/javascript": "code", "application/x-shellscript": "code", "application/sql": "code",
    "application/x-php": "code", "application/x-perl": "code", "application/x-ruby": "code",
    "application/x-ipynb+json": "code", "application/x-awk": "code", "application/x-csh": "code",
    "application/x-java-class": "executable", "text/x-patch": "code", "text/x-diff": "code",
    "text/csv": "data", "text/x-csv": "data", "text/tab-separated-values": "data",
    "application/json": "data", "application/ld+json": "data", "application/geo+json": "data",
    "application/xml": "data", "text/xml": "data", "application/x-yaml": "data", "application/yaml": "data",
    "application/toml": "data", "application/x-parquet": "data", "application/vnd.apache.parquet": "data",
    "application/x-ndjson": "data", "application/x-hdf": "data", "application/x-hdf5": "data",
    "application/x-netcdf": "data", "application/x-matlab-data": "data",
    "application/x-desktop": "config", "text/x-ini": "config", "application/x-plist": "config",
    "text/x-systemd-unit": "config", "text/x-properties": "config",
    "application/x-sqlite3": "database", "application/vnd.sqlite3": "database", "application/x-sqlite2": "database",
    "application/vnd.ms-access": "database", "application/x-msaccess": "database", "application/x-dbf": "database",
    "application/vnd.oasis.opendocument.database": "database",
    "application/zip": "archive", "application/gzip": "archive", "application/x-gzip": "archive",
    "application/x-tar": "archive", "application/x-bzip": "archive", "application/x-bzip2": "archive",
    "application/x-xz": "archive", "application/zstd": "archive", "application/x-7z-compressed": "archive",
    "application/vnd.rar": "archive", "application/x-rar": "archive", "application/x-lzma": "archive",
    "application/x-lzip": "archive", "application/x-compress": "archive", "application/x-cpio": "archive",
    "application/x-archive": "archive", "application/x-lha": "archive", "application/x-arj": "archive",
    "application/java-archive": "archive", "application/x-java-archive": "archive",
    "application/vnd.ms-cab-compressed": "archive", "application/x-lz4": "archive",
    "application/x-iso9660-image": "disk_image", "application/x-cd-image": "disk_image",
    "application/x-raw-disk-image": "disk_image", "application/x-apple-diskimage": "disk_image",
    "application/x-deb": "installer", "application/vnd.debian.binary-package": "installer",
    "application/x-rpm": "installer", "application/x-msi": "installer", "application/x-ms-dos-executable": "executable",
    "application/vnd.appimage": "installer", "application/x-iso9660-appimage": "installer",
    "application/vnd.flatpak": "installer", "application/vnd.snap": "installer",
    "application/vnd.android.package-archive": "app",
    "application/x-executable": "executable", "application/x-sharedlib": "executable",
    "application/x-pie-executable": "executable", "application/x-object": "executable",
    "application/x-mach-binary": "executable", "application/vnd.microsoft.portable-executable": "executable",
    "application/x-msdownload": "executable", "application/x-msdos-program": "executable",
    "application/wasm": "executable", "application/x-java": "executable",
    "application/vnd.ms-fontobject": "font",
    "message/rfc822": "mail", "application/mbox": "mail", "application/vnd.ms-outlook": "mail",
    "application/pgp-keys": "key", "application/pgp-signature": "key", "application/pgp-encrypted": "key",
    "application/x-pem-file": "key", "application/pkcs12": "key", "application/x-pkcs12": "key",
    "application/pkcs8": "key", "application/x-x509-ca-cert": "key", "application/x-x509-user-cert": "key",
    "application/pkix-cert": "key", "application/x-keepass2": "key", "application/x-pkcs7-certificates": "key",
    "application/x-partial-download": "temp", "application/x-trash": "backup", "text/x-log": "log",
    "application/ogg": "audio", "application/vnd.rn-realmedia": "video", "application/x-matroska": "video",
    "application/mxf": "video", "application/x-mpegurl": "video", "application/vnd.apple.mpegurl": "video",
    "application/x-blender": "design", "application/x-qemu-disk": "vm", "application/x-vmdk": "vm",
}
# (prefijo, categoría), en orden; después de MIME_EXACT.
MIME_PREFIX = [
    ("image/", "image"), ("video/", "video"), ("audio/", "audio"), ("font/", "font"), ("model/", "design"),
    ("application/x-font", "font"), ("application/font", "font"),
    ("application/vnd.openxmlformats-officedocument", "document"),
    ("application/vnd.oasis.opendocument", "document"), ("application/vnd.ms-", "document"),
    ("application/vnd.apple.", "document"), ("application/x-compressed-", "archive"),
    ("application/x-virtualbox-", "vm"), ("application/x-vmware", "vm"), ("application/x-vhd", "vm"),
    ("text/x-", "code"),
]

LINGUIST_TYPE = {"programming": "code", "markup": "code", "data": "data", "prose": "document"}


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "crewdeck-gen-filetypes"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def load_source(spec):
    data = fetch(spec["url"])
    got = hashlib.sha256(data).hexdigest()
    if got != spec["sha256"]:
        sys.exit(f"SHA-256 de {spec['url']} no coincide: esperado {spec['sha256']}, obtenido {got}")
    return data


def mime_category(mime, parents, seen=None):
    """-> (categoría, tipo que dio la categoría) o (None, None)."""
    if mime in MIME_EXACT:
        return MIME_EXACT[mime], mime
    for prefix, cat in MIME_PREFIX:
        if mime.startswith(prefix):
            return cat, mime
    seen = seen or set()
    seen.add(mime)
    for p in sorted(parents.get(mime, ())):
        if p not in seen and p != "application/octet-stream":
            c = mime_category(p, parents, seen)
            if c[0]:
                return c
    return None, None


def parse_mime(data):
    """-> (ext, compound, names), cada uno {clave: (categoría, peso, tipo, débil)}."""
    root = ET.fromstring(data)
    ns = "{http://www.freedesktop.org/standards/shared-mime-info}"
    parents, types = {}, []
    for mt in root.iter(ns + "mime-type"):
        t = mt.get("type")
        parents[t] = {s.get("type") for s in mt.findall(ns + "sub-class-of")}
        types.append(mt)
    ext, comp, names = {}, {}, {}
    for mt in types:
        t = mt.get("type")
        cat, source = mime_category(t, parents)
        if not cat:
            continue
        # Débil: la categoría viene de un tipo de texto genérico; Linguist sabe más.
        weak = source.startswith("text/") and source not in MIME_EXACT or source == "text/plain"
        for g in mt.findall(ns + "glob"):
            pat, weight = g.get("pattern"), int(g.get("weight", "50"))
            if "/" in pat or pat.endswith("~"):
                continue
            if pat.startswith("*."):
                key, table = pat[2:].lower(), ext
            elif not re.search(r"[*?\[]", pat):
                key, table = pat, names
            else:
                continue
            if re.search(r"[*?\[]", key) or not key:
                continue
            if table is ext and "." in key:
                table = comp
            cand = (cat, weight, t, weak)
            old = table.get(key)
            # Gana el peso mayor; a igual peso, el tipo MIME menor (orden estable).
            if old is None or (-cand[1], cand[2]) < (-old[1], old[2]):
                table[key] = cand
    return ext, comp, names


def parse_linguist(data):
    langs = yaml.safe_load(data)
    ext, names = {}, {}
    for name in sorted(langs):
        spec = langs[name]
        cat = LINGUIST_TYPE.get(spec.get("type"))
        if not cat:
            continue
        for e in spec.get("extensions", []) or []:
            e = e.lstrip(".").lower()
            if e and "." not in e:
                ext.setdefault(e, (cat, name))
        for f in spec.get("filenames", []) or []:
            names.setdefault(f, (cat, name))
    return ext, names


def seed_table(seed):
    out = {}
    for cat, words in seed.items():
        assert cat in CATEGORIES, cat
        for w in words.replace("<CR>", "\r").split(" "):
            assert w not in out, f"duplicado en la tabla manual: {w}"
            out[w] = cat
    return out


def merge(seed, mime, linguist, report, label):
    """seed {k: cat}; mime {k: (cat, peso, tipo, débil)}; linguist {k: (cat, lenguaje)}."""
    out = dict(seed)
    keys = set(mime) | set(linguist)
    for k in sorted(keys - set(seed)):
        m, ling = mime.get(k), linguist.get(k)
        if m and not m[3]:
            pick = m[0]
        elif ling:
            pick = ling[0]
        elif m:
            pick = m[0]
        else:
            continue
        for src, c in (("mime", m[0] if m else None), ("linguist", ling[0] if ling else None)):
            if c and c != pick:
                report.append(f"{label} {k}: {pick} (otra fuente: {src}={c})")
        out[k] = pick
    return out


def toml_key(k):
    return k if re.fullmatch(r"[A-Za-z0-9_-]+", k) else json.dumps(k, ensure_ascii=False)


def main():
    lock = json.loads((HERE / "sources.lock.json").read_text())
    l_data = load_source(lock["linguist"])
    s_data = load_source(lock["shared_mime_info"])
    l_ext, l_names = parse_linguist(l_data)
    m_ext, m_comp, m_names = parse_mime(s_data)
    report = []
    ext = merge(seed_table(SEED_EXT), m_ext, l_ext, report, "ext")
    comp = merge(seed_table(SEED_COMPOUND), m_comp, {}, report, "compound")
    names = merge(seed_table(SEED_NAMES), m_names, l_names, report, "name")
    # Sin claves repetidas entre tablas: el nombre exacto gana a la extensión.
    for k in sorted(set(ext) & set(names)):
        report.append(f"ext {k}: retirada (es también nombre exacto)")
        del ext[k]
    for k in sorted(set(comp) & (set(ext) | set(names))):
        del comp[k]

    lines = [
        "# GENERADO por tools/gen_filetypes/gen.py. No editar a mano: las correcciones van en",
        "# filetypes.overrides.toml. Regenerar: tools/gen_filetypes/run.sh",
        "#",
        "# Fuentes (versión fijada y SHA-256 en tools/gen_filetypes/sources.lock.json):",
        f"#   GitHub Linguist {lock['linguist']['version']}, lib/linguist/languages.yml, licencia MIT",
        f"#     {lock['linguist']['license_url']}",
        f"#   shared-mime-info {lock['shared_mime_info']['version']}, data/freedesktop.org.xml.in,",
        "#     GPL-2.0-or-later (compatible con GPL-3.0)",
        f"#     {lock['shared_mime_info']['license_url']}",
        "#   Tabla manual de tools/gen_filetypes/gen.py (SEED_*): propia, gana a las dos fuentes.",
        "# Detalle de licencias: docs/recon/licencias.md",
        "#   Linguist: Copyright (c) 2017 GitHub, Inc. (MIT)",
        "",
        f"schema_version = {SCHEMA_VERSION}",
        "",
    ]
    for cid, label in CATEGORIES.items():
        lines += [f"[categories.{cid}]", f"label = {json.dumps(label, ensure_ascii=False)}", ""]
    for title, table in (("extensions", ext), ("compound", comp), ("names", names)):
        lines.append(f"[{title}]")
        for k in sorted(table):
            lines.append(f"{toml_key(k)} = {json.dumps(table[k])}")
        lines.append("")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes("\n".join(lines).encode("utf-8"))
    sys.stderr.write("\n".join(report) + "\n")
    sys.stderr.write(f"extensions={len(ext)} compound={len(comp)} names={len(names)}\n")


if __name__ == "__main__":
    main()
