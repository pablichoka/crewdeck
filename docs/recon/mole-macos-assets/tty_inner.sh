#!/bin/sh
# usage: tty_inner.sh EXITFILE ARGS...   (runs inside the pty created by script(1))
exitfile="$1"; shift
perl "$ALARM_PL" "$@"
echo $? > "$exitfile"
