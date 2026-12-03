#!/bin/sh
# crewdeck falso: sale al instante pero deja un nieto vivo con stdout/stderr abiertos (como un `mo` colgado).
# Guarda el pid del nieto en $STUB_PIDFILE.
sleep 30 &
echo $! > "$STUB_PIDFILE"
exit 0
