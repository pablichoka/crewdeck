#!/usr/bin/env python3
"""Deriva, a partir de los paquetes buenos de `build-mole.sh --package`, las carpetas de origen de los
escenarios de 12.10 (solo claves de PRUEBA, sin contraseña, de core/tests/fixtures/pkg/).

    mkpkgs.py --old <dir con core/linux> --new <dir con core/linux> --out <dir>
              --key test.key --other-key other.key [--arch aarch64] [--crewdeck-schema N]

Cada resultado es una carpeta de origen completa (`<out>/<nombre>/core/linux/`): archivo, manifiesto,
index.json, SHA256SUMS y, si procede, SHA256SUMS.minisig firmado con `minisign`. Los hashes se
recalculan siempre que se toca algo, salvo en el escenario 3 (que debe quedar incoherente).
Solo biblioteca estándar y el binario `minisign`.
"""
import argparse
import gzip
import hashlib
import io
import json
import os
import shutil
import subprocess
import sys
import tarfile


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read_package(core_dir, arch):
    """(manifest, {ruta: (bytes, modo)}, bytes del -src.tar.gz)"""
    index = json.load(open(os.path.join(core_dir, "index.json")))
    entry = next(p for p in index["packages"] if p["arch"] == arch)
    manifest = json.load(open(os.path.join(core_dir, entry["manifest"])))
    tree = {}
    with tarfile.open(os.path.join(core_dir, manifest["archive"]["name"])) as tf:
        for m in tf.getmembers():
            if m.isfile():
                rel = m.name.split("/", 1)[1]
                tree[rel] = (tf.extractfile(m).read(), m.mode & 0o777)
    src = open(os.path.join(core_dir, manifest["source"]["name"]), "rb").read()
    return manifest, tree, src


def targz(root, tree, extra=()):
    """tar.gz determinista: raíz, ficheros ordenados, dueño 0:0. `extra` = TarInfo ya armados."""
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tf:
        d = tarfile.TarInfo(root)
        d.type, d.mode = tarfile.DIRTYPE, 0o755
        tf.addfile(d)
        for rel in sorted(tree):
            data, mode = tree[rel]
            t = tarfile.TarInfo(f"{root}/{rel}")
            t.size, t.mode = len(data), mode
            tf.addfile(t, io.BytesIO(data))
        for t, data in extra:
            tf.addfile(t, io.BytesIO(data) if data is not None else None)
    out = io.BytesIO()
    with gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as g:
        g.write(raw.getvalue())
    return out.getvalue()


def sign(directory, key):
    sig = os.path.join(directory, "SHA256SUMS.minisig")
    if os.path.exists(sig):
        os.remove(sig)
    if key:
        subprocess.run(
            ["minisign", "-S", "-s", key, "-m", os.path.join(directory, "SHA256SUMS"),
             "-x", sig, "-t", "firma de prueba de crewdeck"],
            check=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)


def seal(directory, key):
    """index.json ya está escrito; SHA256SUMS de todo lo demás y firma."""
    lines = []
    for name in sorted(os.listdir(directory)):
        if name.startswith("SHA256SUMS"):
            continue
        lines.append(f"{sha(open(os.path.join(directory, name), 'rb').read())}  {name}")
    open(os.path.join(directory, "SHA256SUMS"), "w").write("\n".join(lines) + "\n")
    sign(directory, key)


def write_origin(out, name, manifest, archive, src, key, arch, mutate_manifest=None):
    """Escribe `<out>/<name>/core/linux/` con una sola arquitectura."""
    d = os.path.join(out, name, "core", "linux")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    manifest = json.loads(json.dumps(manifest))
    manifest["archive"] = {"name": manifest["archive"]["name"], "sha256": sha(archive), "size": len(archive)}
    open(os.path.join(d, manifest["archive"]["name"]), "wb").write(archive)
    open(os.path.join(d, manifest["source"]["name"]), "wb").write(src)
    manifest["source"]["sha256"] = sha(src)
    if mutate_manifest:
        mutate_manifest(manifest)
    mname = f"mole-{manifest['version']}-linux-{arch}.manifest.json"
    open(os.path.join(d, mname), "w").write(json.dumps(manifest, indent=2) + "\n")
    index = {"format": 1, "os": "linux", "version": manifest["version"],
             "packages": [{"arch": arch, "manifest": mname}]}
    open(os.path.join(d, "index.json"), "w").write(json.dumps(index, indent=2) + "\n")
    seal(d, key)
    return d


def retag(manifest, version, build_rev):
    """Mismo contenido, otra versión de paquete (más nueva): nombres, raíz y manifiesto."""
    old = manifest["version"]
    m = json.loads(json.dumps(manifest).replace(old, version))
    m["build_rev"] = build_rev
    m["built_at"] = "2026-12-03T10:00:00Z"
    return m


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old", required=True)
    ap.add_argument("--new", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--key", required=True)
    ap.add_argument("--other-key", required=True)
    ap.add_argument("--arch", default="aarch64")
    ap.add_argument("--schema", type=int, default=1, help="SCHEMA_VERSION de este crewdeck")
    a = ap.parse_args()
    arch, key = a.arch, a.key

    def pack(manifest, tree):
        return targz(manifest["root"], tree)

    # --- buenos, firmados: old (0.8.0-cd1) y new (0.8.0-g5727040-cd1) --------------------------
    mo, to, so = read_package(os.path.join(a.old, "core", "linux"), arch)
    mn, tn, sn = read_package(os.path.join(a.new, "core", "linux"), arch)
    assert mo["version"] == "0.8.0-cd1", mo["version"]
    assert mn["version"] == "0.8.0-g5727040-cd1", mn["version"]
    write_origin(a.out, "old", mo, pack(mo, to), so, key, arch)
    write_origin(a.out, "old-unsigned", mo, pack(mo, to), so, None, arch)
    write_origin(a.out, "new", mn, pack(mn, tn), sn, key, arch)
    write_origin(a.out, "new-unsigned", mn, pack(mn, tn), sn, None, arch)

    # --- candidato sano más nuevo: 0.8.0-g5727040-cd2 (base de los escenarios que fallan) --------
    m2 = retag(mn, "0.8.0-g5727040-cd2", 2)
    src2 = sn
    m2["source"]["name"] = f"mole-{m2['version']}-src.tar.gz"
    good2 = pack(m2, tn)
    write_origin(a.out, "newer", m2, good2, src2, key, arch)

    # 3: un byte del .tar.gz cambiado después de firmar; SHA256SUMS y firma sin tocar
    d = write_origin(a.out, "s3-corrupt", m2, good2, src2, key, arch)
    p = os.path.join(d, m2["archive"]["name"])
    b = bytearray(open(p, "rb").read())
    b[len(b) // 2] ^= 0xFF
    open(p, "wb").write(bytes(b))

    # 4: sin firma / firmado con otra clave (la buena es `newer`)
    write_origin(a.out, "s4-unsigned", m2, good2, src2, None, arch)
    write_origin(a.out, "s4-wrongkey", m2, good2, src2, a.other_key, arch)

    # 5: contrato incompatible (hashes y firma recalculados)
    write_origin(a.out, "s5-schema", m2, good2, src2, key, arch,
                 lambda m: m["schema_compat"].update(min=a.schema + 1))
    write_origin(a.out, "s5-mincrewdeck", m2, good2, src2, key, arch,
                 lambda m: m.update(min_crewdeck="99.0.0"))

    # 6: bin/status-go sale con 1 (hashes coherentes) y paquete sin el parche 0001
    t6 = dict(tn)
    t6["bin/status-go"] = (b"#!/bin/sh\nexit 1\n", 0o755)
    m6 = json.loads(json.dumps(m2))
    for f in m6["files"]:
        if f["path"] == "bin/status-go":
            f["sha256"] = sha(t6["bin/status-go"][0])
    write_origin(a.out, "s6-smoke", m6, pack(m6, t6), src2, key, arch)
    write_origin(a.out, "s6-nopatch", m2, good2, src2, key, arch,
                 lambda m: m.update(patches=[p for p in m["patches"] if p["name"] != "0001-no-sudo.patch"]))

    # 7: archivos inseguros con hashes coherentes (llegan hasta el desempaquetado)
    def evil(name, member):
        info, content = member
        archive = targz(m2["root"], tn, extra=[(info, content)])
        write_origin(a.out, name, m2, archive, src2, key, arch)

    t = tarfile.TarInfo("../fuera-de-staging")
    t.size, t.mode = 6, 0o644
    evil("s7-dotdot", (t, b"fuera\n"))
    t = tarfile.TarInfo("/tmp/crewdeck-s7-absoluta")
    t.size, t.mode = 6, 0o644
    evil("s7-absolute", (t, b"fuera\n"))
    t = tarfile.TarInfo(f"{m2['root']}/enlace")
    t.type, t.linkname, t.mode = tarfile.SYMTYPE, "/etc/passwd", 0o777
    evil("s7-symlink", (t, None))

    print("origenes:", ", ".join(sorted(os.listdir(a.out))))


if __name__ == "__main__":
    sys.exit(main())
