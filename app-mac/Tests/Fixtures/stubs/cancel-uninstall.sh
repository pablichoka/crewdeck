#!/bin/sh
# crewdeck falso de `software uninstall --apply`: guarda su pid, espera y, al recibir SIGTERM, escribe
# el informe parcial (el .app movido, un resto pendiente, cancelled=true) y sale con 143.
echo $$ > "$STUB_PIDFILE"
trap 'kill $pid 2>/dev/null; printf "%s\n" "{\"schema_version\":1,\"kind\":\"software_uninstall\",\"data\":{\"mode\":\"applied\",\"app\":{\"bundle_id\":\"com.acme.foo\",\"name\":\"Foo\",\"path\":\"/Applications/Foo.app\",\"size_bytes\":1000,\"running\":false},\"items\":[{\"path\":\"/Applications/Foo.app\",\"role\":\"app\",\"confidence\":null,\"category\":null,\"size_bytes\":1000,\"status\":\"done\",\"trash_path\":\"/Users/user/.Trash/Foo.app\",\"detail\":null},{\"path\":\"/Users/user/Library/Caches/com.acme.foo\",\"role\":\"leftover\",\"confidence\":\"exacta\",\"category\":\"caches\",\"size_bytes\":10,\"status\":\"pending\",\"trash_path\":null,\"detail\":\"cancelado antes de moverlo\"}],\"freed_bytes\":1000,\"homebrew_cask\":null,\"cancelled\":true}}"; exit 143' TERM
sleep 30 &
pid=$!
wait $pid
