#!/usr/bin/env bash
# mo falso: devuelve las muestras reales de contracts/samples según los argumentos. Solo lee.
#   FAKE_MO_OS       macos | linux
#   FAKE_MO_SAMPLES  carpeta de muestras del sistema (contracts/samples/macos, .../linux/debian-arm64…)
# Argumentos sin muestra: mensaje en stderr y salida 9 (el CLI lo convierte en `backend_failed`).
set -u
S="${FAKE_MO_SAMPLES:?FAKE_MO_SAMPLES sin definir}"
OS="${FAKE_MO_OS:?FAKE_MO_OS sin definir}"
emit() { if [ -f "$1" ]; then cat "$1"; else echo "fake-mo: falta la muestra $1" >&2; exit 9; fi; }
args="$*"
case "$OS:$args" in
  *:"--version") echo "Mole version 1.75.0" ;;
  macos:"status --json") emit "$S/status-json.notty.stdout" ;;
  macos:analyze\ --json*) emit "$S/analyze-json-downloads.notty.stdout" ;;
  macos:"clean --dry-run --json") emit "$S/clean-json/notty.stdout" ;;
  macos:"optimize --dry-run --json") emit "$S/optimize-json/notty.stdout" ;;
  macos:"uninstall --list") emit "$S/uninstall-list-warm.notty.stdout" ;;
  linux:"status --json") emit "$S/status-json/notty.stdout" ;;
  linux:analyze\ --json*) emit "$S/analyze-json-home/notty.stdout" ;;
  linux:"clean --dry-run --json") emit "$S/clean-json/notty.stdout" ;;
  linux:"clean --json") emit "$S/clean-json/real.stdout" ;;
  linux:"optimize --dry-run --json") emit "$S/optimize-json/notty.stdout" ;;
  linux:"optimize --json") emit "$S/optimize-json/real.stdout" ;;
  linux:"uninstall --list") emit "$S/uninstall-list/notty.stdout" ;;
  *) echo "fake-mo: sin muestra para: $args" >&2; exit 9 ;;
esac
