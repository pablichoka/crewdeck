#!/bin/sh
# SOLO AUDITORIA: finge una sesion sudo activa (sale 0, no ejecuta nada) y anota la llamada
echo "ppid=$PPID cmd=sudo $*" >> "${CREWDECK_SUDO_LOG:-/tmp/sudo-permissive/calls.log}"
exit 0
