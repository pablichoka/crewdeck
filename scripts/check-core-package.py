#!/usr/bin/env python3
"""Comprueba una carpeta de origen de paquetes de Mole (12.2 a 12.4, contracts/core-package.md).

    scripts/check-core-package.py <dist/core/<so>>

Solo biblioteca estandar. Sale con 0 si todo es valido; con 1 e imprime cada fallo si no.
Comprueba: SHA256SUMS contra los ficheros, index.json, cada manifest (campos de 12.3, hash y
tamano del archivo, hash de la fuente), el archivo (una raiz `<root>/`, solo ficheros y
directorios, sin rutas absolutas ni `..`, permisos 644/755, dueno 0:0) y que `files` del
manifest coincida con el contenido (rutas, sha256 y modo).
"""
import hashlib
import json
import os
import sys
import tarfile


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    folder = argv[1]
    errors = []

    def fail(msg):
        errors.append(msg)

    sums_path = os.path.join(folder, "SHA256SUMS")
    sums = {}
    with open(sums_path) as f:
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            digest, _, name = line.partition("  ")
            sums[name] = digest
    for name, digest in sums.items():
        p = os.path.join(folder, name)
        if not os.path.isfile(p):
            fail(f"SHA256SUMS nombra {name}, que no existe")
        elif sha256_file(p) != digest:
            fail(f"SHA256SUMS: {name} no coincide")
    present = set(os.listdir(folder)) - {"SHA256SUMS", "SHA256SUMS.minisig"}
    if present != set(sums):
        fail(f"SHA256SUMS cubre {sorted(sums)} y la carpeta tiene {sorted(present)}")

    index = json.load(open(os.path.join(folder, "index.json")))
    if index.get("format") != 1 or "os" not in index or "version" not in index:
        fail("index.json: format/os/version")
    manifests = []
    for pkg in index.get("packages", []):
        manifests.append((pkg["arch"], pkg["manifest"]))
    if not manifests:
        fail("index.json sin paquetes")

    for arch, mname in manifests:
        m = json.load(open(os.path.join(folder, mname)))
        tag = f"{mname}"
        if m.get("format") != 1:
            fail(f"{tag}: format != 1")
        for key in ("name", "version", "os", "arch", "mole", "build_rev", "patches", "schema_compat",
                    "min_crewdeck", "archive", "root", "entrypoint", "files", "source", "license",
                    "built_with", "built_at"):
            if key not in m:
                fail(f"{tag}: falta {key}")
        if m.get("arch") != arch or m.get("os") != index.get("os") or m.get("version") != index.get("version"):
            fail(f"{tag}: no coincide con index.json")
        if m.get("license") != "GPL-3.0" or m.get("name") != "mole" or m.get("entrypoint") != "mo":
            fail(f"{tag}: license/name/entrypoint")
        if m["schema_compat"].get("max", 0) is not None or not isinstance(m["schema_compat"].get("min"), int):
            fail(f"{tag}: schema_compat")
        if "+" in m["archive"]["name"]:
            fail(f"{tag}: '+' en el nombre del archivo")
        apath = os.path.join(folder, m["archive"]["name"])
        if sha256_file(apath) != m["archive"]["sha256"]:
            fail(f"{tag}: archive.sha256")
        if os.path.getsize(apath) != m["archive"]["size"]:
            fail(f"{tag}: archive.size")
        spath = os.path.join(folder, m["source"]["name"])
        if not os.path.isfile(spath) or sha256_file(spath) != m["source"]["sha256"]:
            fail(f"{tag}: source.sha256")
        for need in (m["archive"]["name"], mname, m["source"]["name"], "index.json"):
            if need not in sums:
                fail(f"{tag}: {need} no esta en SHA256SUMS")

        root = m["root"]
        seen = {}
        with tarfile.open(apath, "r:gz") as tf:
            for ti in tf:
                n = ti.name
                if n.startswith("/") or ".." in n.split("/"):
                    fail(f"{tag}: ruta peligrosa {n}")
                if n.rstrip("/") != root and not n.startswith(root + "/"):
                    fail(f"{tag}: {n} fuera de la raiz {root}")
                if not (ti.isreg() or ti.isdir()):
                    fail(f"{tag}: {n} no es fichero ni directorio (tipo {ti.type!r})")
                    continue
                if ti.uid != 0 or ti.gid != 0:
                    fail(f"{tag}: {n} dueno {ti.uid}:{ti.gid}")
                perm = ti.mode & 0o7777
                if perm not in (0o644, 0o755):
                    fail(f"{tag}: {n} permisos {oct(perm)}")
                if ti.isdir() and perm != 0o755:
                    fail(f"{tag}: directorio {n} con permisos {oct(perm)}")
                if ti.isreg():
                    rel = n[len(root) + 1:]
                    fobj = tf.extractfile(ti)
                    seen[rel] = (sha256_bytes(fobj.read() if fobj else b""), format(perm, "o"))
        declared = {f["path"]: (f["sha256"], f["mode"]) for f in m["files"]}
        for path in sorted(set(declared) - set(seen)):
            fail(f"{tag}: files declara {path} que no esta en el archivo")
        for path in sorted(set(seen) - set(declared)):
            fail(f"{tag}: el archivo tiene {path} que files no declara")
        for path in sorted(set(seen) & set(declared)):
            if seen[path] != declared[path]:
                fail(f"{tag}: {path} difiere (archivo {seen[path]} / manifest {declared[path]})")
        for need in ("LICENSE", "CREWDECK-NOTICE.md", m["entrypoint"]):
            if need not in declared:
                fail(f"{tag}: falta {need} en el arbol")
        if declared.get(m["entrypoint"], ("", ""))[1] != "755":
            fail(f"{tag}: {m['entrypoint']} sin bit de ejecucion")
        print(f"ok {mname}: {len(declared)} ficheros, archivo {m['archive']['size']} B")

    if errors:
        for e in errors:
            print("FALLO:", e)
        return 1
    print("todo correcto")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
