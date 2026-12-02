#!/bin/sh
# Regenera core/data/filetypes.toml en un contenedor efímero (C-11).
# Las fuentes se descargan dentro del contenedor y se verifican con sources.lock.json.
# Uso, desde cualquier carpeta: tools/gen_filetypes/run.sh
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
exec docker run --rm -v "$ROOT":/src -w /src python:3-slim sh -c \
  'pip install --quiet --no-cache-dir --disable-pip-version-check --root-user-action=ignore pyyaml==6.0.2 && python tools/gen_filetypes/gen.py'
