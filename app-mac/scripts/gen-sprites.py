#!/usr/bin/env python3
"""gen-sprites.py: genera los PNG de los monigotes y del icono a partir de los mapas de texto.

    python3 app-mac/scripts/gen-sprites.py [--check]

Fuente de verdad: Resources/Monigotes/src/<id>.txt (monigotes de 32x32) e icono.txt (icono 32x32).
Formato: líneas «<carácter> #RRGGBB» (leyenda), «---», y uno o más fotogramas de 32 líneas
separados por «---». «.» es transparente. Solo stdlib; salida determinista (--check no escribe y
falla si los PNG versionados no coinciden con los mapas).

Salida (nearest-neighbour, sin suavizar):
  Resources/Monigotes/<id>.png, <id>@4x.png, <id>@8x.png   (fotograma 1)
  Resources/Monigotes/<id>-2.png, <id>-2@4x.png, <id>-2@8x.png (fotograma 2, si existe)
  Resources/Icon/icono-1024.png y Resources/Icon/AppIcon.icns (iconos 128/256/512/1024 PNG)
"""
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "Resources"
SRC = ROOT / "Monigotes" / "src"
GRID = 32
HELPERS = ["medico", "cartografo", "barrendero", "mayordomo", "mecanico", "agentes", "diagnostico"]


def parse(path):
    head, *frames = path.read_text().split("---\n")
    palette = {}
    for line in head.strip().splitlines():
        ch, hexv = line.split()
        palette[ch] = tuple(int(hexv[i:i + 2], 16) for i in (1, 3, 5)) + (255,)
    out = []
    for f in frames:
        rows = f.strip("\n").split("\n")
        assert len(rows) == GRID and all(len(r) == GRID for r in rows), f"{path.name}: el fotograma no es {GRID}x{GRID}"
        for r in rows:
            for ch in r:
                assert ch == "." or ch in palette, f"{path.name}: «{ch}» no está en la leyenda"
        out.append([[palette[ch] if ch != "." else (0, 0, 0, 0) for ch in r] for r in rows])
    return out


def png(pixels, scale):
    h, w = len(pixels), len(pixels[0])
    raw = bytearray()
    for row in pixels:
        line = b"".join(bytes(p) for p in row for _ in range(scale))
        raw += (b"\x00" + line) * scale

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    ihdr = struct.pack(">IIBBBBB", w * scale, h * scale, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")


def icns(pixels):
    parts = b""
    for tag, scale in ((b"icp5", 1), (b"icp6", 2), (b"ic07", 4), (b"ic08", 8), (b"ic09", 16), (b"ic10", 32)):
        data = png(pixels, scale)
        parts += tag + struct.pack(">I", len(data) + 8) + data
    return b"icns" + struct.pack(">I", len(parts) + 8) + parts


def outputs():
    files = {}
    for name in HELPERS:
        for i, frame in enumerate(parse(SRC / f"{name}.txt")):
            stem = name if i == 0 else f"{name}-{i + 1}"
            for suffix, scale in (("", 1), ("@4x", 4), ("@8x", 8)):
                files[ROOT / "Monigotes" / f"{stem}{suffix}.png"] = png(frame, scale)
    icon = parse(SRC / "icono.txt")[0]
    # Inicio no tiene ayudante: su monigote (barra lateral) es el icono de la app.
    for suffix, scale in (("", 1), ("@4x", 4), ("@8x", 8)):
        files[ROOT / "Monigotes" / f"inicio{suffix}.png"] = png(icon, scale)
    files[ROOT / "Icon" / "icono-1024.png"] = png(icon, 32)
    files[ROOT / "Icon" / "AppIcon.icns"] = icns(icon)
    return files


def main():
    files = outputs()
    if "--check" in sys.argv:
        stale = [p.name for p, data in files.items() if not p.exists() or p.read_bytes() != data]
        if stale:
            sys.exit("PNG desactualizados: " + ", ".join(stale))
        print(f"{len(files)} ficheros al día")
        return
    for p, data in files.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)
    print(f"{len(files)} ficheros escritos")


main()
