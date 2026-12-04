#!/usr/bin/env python3
"""icon-check.py: comprueba el PNG del icono (solo stdlib).

    python3 app-mac/scripts/icon-check.py Resources/Icon/icono-1024.png

Falla si no mide 1024 x 1024, si no es RGBA de 8 bits, si las esquinas no son totalmente transparentes
(alfa 0 fuera del squircle: sin marco ni fondo), si el centro del squircle no es opaco, o si aparece alguno de
los colores de los cuatro puntos del icono antiguo (cian, magenta, ámbar, violeta).
"""
import struct
import sys
import zlib

OLD_DOTS = {"cian": (0, 229, 255), "magenta": (255, 43, 214), "ámbar": (255, 176, 0), "violeta": (178, 102, 255)}


def decode(path):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "no es un PNG"
    pos, idat, ihdr = 8, b"", None
    while pos < len(data):
        n, tag = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if tag == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif tag == b"IDAT":
            idat += body
        pos += 12 + n
    w, h, depth, ctype, _, _, interlace = ihdr
    assert (depth, ctype, interlace) == (8, 6, 0), f"se espera RGBA de 8 bits sin entrelazar, hay {ihdr}"
    raw = zlib.decompress(idat)
    stride, bpp = w * 4, 4
    rows, prev = [], bytearray(stride)
    for y in range(h):
        f = raw[y * (stride + 1)]
        cur = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        if f == 1:
            for i in range(bpp, stride):
                cur[i] = (cur[i] + cur[i - bpp]) & 255
        elif f == 2:
            for i in range(stride):
                cur[i] = (cur[i] + prev[i]) & 255
        elif f == 3:
            for i in range(stride):
                left = cur[i - bpp] if i >= bpp else 0
                cur[i] = (cur[i] + (left + prev[i]) // 2) & 255
        elif f == 4:
            for i in range(stride):
                a = cur[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                cur[i] = (cur[i] + pred) & 255
        rows.append(cur)
        prev = cur
    return w, h, rows


def main():
    w, h, rows = decode(sys.argv[1])
    errors = []
    if (w, h) != (1024, 1024):
        errors.append(f"mide {w} x {h}, no 1024 x 1024")
    alpha = lambda x, y: rows[y][x * 4 + 3]
    # Esquinas: el squircle deja 100 px de margen y sus esquinas redondeadas; 60 x 60 de cada esquina son transparentes.
    for name, (x0, y0) in {"sup-izq": (0, 0), "sup-der": (w - 60, 0), "inf-izq": (0, h - 60), "inf-der": (w - 60, h - 60)}.items():
        worst = max(alpha(x, y) for y in range(y0, y0 + 60) for x in range(x0, x0 + 60))
        if worst != 0:
            errors.append(f"esquina {name} no transparente (alfa máx {worst})")
    if alpha(w // 2, 130) != 255 or alpha(130, h // 2) != 255:
        errors.append("el borde del squircle no es opaco")
    # Marco o fondo: la fila de borde de la imagen (y la de 10 px) ha de ser transparente; la sombra solo llega
    # a unas decenas de px del squircle.
    for y in (0, 10, h - 10, h - 1):
        for x in range(0, w, 8):
            px = rows[y][x * 4:x * 4 + 4]
            if px[3] > 8:
                errors.append(f"hay alfa {px[3]} fuera del margen en ({x},{y})")
                break
    found = {k: 0 for k in OLD_DOTS}
    for row in rows:
        for x in range(0, w * 4, 4):
            if row[x + 3] < 200:
                continue
            for k, (r, g, b) in OLD_DOTS.items():
                if abs(row[x] - r) + abs(row[x + 1] - g) + abs(row[x + 2] - b) < 60:
                    found[k] += 1
    for k, n in found.items():
        if n:
            errors.append(f"aparece el color del punto {k} ({n} píxeles)")
    if errors:
        sys.exit("icono no válido: " + "; ".join(errors))
    print(f"icono OK: {w} x {h}, esquinas transparentes, sin colores de puntos")


main()
