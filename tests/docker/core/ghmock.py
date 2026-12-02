#!/usr/bin/env python3
"""GitHub simulado para las pruebas de `crewdeck core` (12.10, escenario 10). Solo biblioteca estándar.

    ghmock.py --root <dir> [--bind 127.0.0.1] [--api-port 8001] [--static-port 8000]
              [--redirect-to http://localhost:8000] [--log <fichero>]

Un solo proceso, dos puertos, un registro:

* API (`--api-port`, 127.0.0.1:8001): `GET /repos/<dueño>/<repo>/releases` devuelve el JSON de releases
  armado con `<root>/gh/<tag>/*` (una release por carpeta; los `assets` son sus ficheros, con `id`
  estable). `GET /repos/<dueño>/<repo>/releases/assets/<id>` responde 302 a
  `<redirect-to>/gh/<tag>/<nombre>` (otra máquina para la regla del token: `127.0.0.1` y `localhost`
  cuentan como distintas). El repo `limitado/...` contesta 403 con las cabeceras de límite de GitHub.
* Estático (`--static-port`, 127.0.0.1:8000): sirve `<root>` entero como carpeta. `/slow/<ruta>` sirve
  lo mismo a 64 KiB cada 0,3 s (para cortar una descarga con `kill -9`).
* Cada petición va al registro como una línea JSON: puerto, método, ruta y cabecera
  `Authorization` (el valor entero, solo para que la prueba compruebe que NO sale por el puerto
  estático ni en la salida de crewdeck; el token de prueba no es un secreto).
"""
import argparse
import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOCK = threading.Lock()


def make_handler(args, port, kind):
    root = os.path.realpath(args.root)

    def log(handler, status):
        line = {"port": port, "method": handler.command, "path": handler.path, "status": status,
                "authorization": handler.headers.get("Authorization"), "accept": handler.headers.get("Accept")}
        with LOCK, open(args.log, "a") as f:
            f.write(json.dumps(line) + "\n")

    def releases():
        out, next_id, assets = [], 1000, {}
        gh = os.path.join(root, "gh")
        for tag in sorted(os.listdir(gh)) if os.path.isdir(gh) else []:
            items = []
            for name in sorted(os.listdir(os.path.join(gh, tag))):
                next_id += 1
                assets[next_id] = (tag, name)
                items.append({"id": next_id, "name": name})
            out.append({"tag_name": tag, "draft": False, "assets": items})
        return out, assets

    class H(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *a):
            pass

        def reply(self, status, body=b"", headers=()):
            log(self, status)
            self.send_response(status)
            for k, v in headers:
                self.send_header(k, v)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            path = self.path.split("?")[0]
            if kind == "api":
                parts = path.strip("/").split("/")
                if len(parts) >= 4 and parts[0] == "repos" and parts[3] == "releases":
                    if parts[1] == "limitado":
                        return self.reply(403, b'{"message":"API rate limit exceeded"}', [
                            ("X-RateLimit-Remaining", "0"),
                            ("X-RateLimit-Reset", str(int(time.time()) + 3600))])
                    if parts[1] != "prueba":
                        return self.reply(404, b'{"message":"Not Found"}')
                    rels, assets = releases()
                    if len(parts) == 4:
                        return self.reply(200, json.dumps(rels).encode(), [("Content-Type", "application/json")])
                    if len(parts) == 6 and parts[4] == "assets" and parts[5].isdigit() and int(parts[5]) in assets:
                        tag, name = assets[int(parts[5])]
                        return self.reply(302, b"", [("Location", f"{args.redirect_to}/gh/{tag}/{name}")])
                return self.reply(404, b'{"message":"Not Found"}')
            slow = path.startswith("/slow/")
            rel = path[len("/slow"):] if slow else path
            full = os.path.realpath(os.path.join(root, rel.lstrip("/")))
            if not full.startswith(root + os.sep) or not os.path.isfile(full):
                return self.reply(404)
            data = open(full, "rb").read()
            if not slow:
                return self.reply(200, data)
            log(self, 200)
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Connection", "close")
            self.end_headers()
            for i in range(0, len(data), 64 * 1024):
                try:
                    self.wfile.write(data[i:i + 64 * 1024])
                    self.wfile.flush()
                except OSError:
                    return
                time.sleep(0.3)

    return H


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--bind", default="127.0.0.1")
    ap.add_argument("--api-port", type=int, default=8001)
    ap.add_argument("--static-port", type=int, default=8000)
    ap.add_argument("--redirect-to", default="http://localhost:8000")
    ap.add_argument("--log", default="/tmp/ghmock.log")
    args = ap.parse_args()
    open(args.log, "w").close()
    servers = []
    for port, kind in ((args.api_port, "api"), (args.static_port, "static")):
        srv = ThreadingHTTPServer((args.bind, port), make_handler(args, port, kind))
        servers.append(srv)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
    print(f"ghmock: api {args.bind}:{args.api_port}, estatico {args.bind}:{args.static_port}, raiz {args.root}", flush=True)
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    main()
