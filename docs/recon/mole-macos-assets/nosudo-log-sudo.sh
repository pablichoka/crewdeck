#!/bin/sh
# variante de /tmp/nosudo/sudo que ademas anota la llamada (solo auditoria)
echo "ppid=$PPID cmd=sudo $*" >> "${CREWDECK_SUDO_LOG:-/tmp/nosudo-log/calls.log}"
echo "crewdeck: sudo bloqueado" >&2
exit 1
