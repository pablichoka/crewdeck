#!/usr/bin/env bash
# f3-scene.sh <carpeta-de-salida>: compila y ejecuta la medición F3 en la ventana real de CrewdeckScene (fuera de pantalla).
set -u
cd "$(dirname "$0")/.."
out="$1"; mkdir -p "$out"
swift build --product CrewdeckScene 2>&1 | grep -E "error|Build" 
SCENE_F3=1 perl -e 'alarm 290; exec @ARGV' .build/debug/CrewdeckScene --out "$out" > "$out/medidas.txt" 2>&1
echo "salida $?"
cut -c1-330 "$out/medidas.txt"
