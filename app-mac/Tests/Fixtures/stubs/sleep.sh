#!/bin/sh
# crewdeck falso (no responde: guarda su pid en $STUB_PIDFILE y duerme)
echo $$ > "$STUB_PIDFILE"; exec sleep 30
