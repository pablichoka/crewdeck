#!/bin/bash
# Los 12 escenarios de 12.10 (aceptación de R21). Se ejecuta DENTRO del contenedor, por inner.sh,
# en tres fases: `prep` y `u1` como usuario `u` (escenarios 1 a 11), `root` como root (12a) y `u2`
# como `u` (12b y 12c). Cada escenario imprime un bloque con las órdenes, su código de salida, el
# JSON, `readlink current previous` y `ls -l <datos>` antes y después, y sus comprobaciones.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib.sh"

W=/home/u/work
ORIG=$W/orig
DIST=$W/dist
SRV=$W/srv
HTTP=http://127.0.0.1:8000
FOLDER_OLD=$DIST/core/linux/
TOKEN=ghp_PRUEBA_0123456789abcdef

prep() {
    mkdir -p "$W" "$DIST" "$SRV/gh"
    note "origenes derivados de los paquetes de build-mole.sh (claves de PRUEBA sin contrasena)"
    cp "$HERE/../../../core/tests/fixtures/pkg/test.key" "$W/test.key"
    cp "$HERE/../../../core/tests/fixtures/pkg/other.key" "$W/other.key"
    python3 "$HERE/mkpkgs.py" --old /art/old --new /art/new --out "$ORIG" \
        --key "$W/test.key" --other-key "$W/other.key" || exit 1
    # dist/ completa (12.2): install.sh + binario con clave de prueba + SHA256SUMS + core/linux
    cp "$HERE/../../../install.sh" "$DIST/install.sh"
    chmod 755 "$DIST/install.sh"
    cp /art/bin-key/crewdeck-*-linux-aarch64.tar.gz /art/bin-key/SHA256SUMS "$DIST/"
    mkdir -p "$DIST/core"
    cp -r "$ORIG/old/core/linux" "$DIST/core/linux"
    # servidor HTTP: el paquete nuevo en /core/linux/, el cd2 en /newer/ y /slow/newer/, y las
    # releases simuladas de GitHub en /gh/<tag>/
    cp "$DIST"/crewdeck-*.tar.gz "$DIST/SHA256SUMS" "$SRV/"
    mkdir -p "$SRV/core" "$SRV/newer/core"
    cp -r "$ORIG/new/core/linux" "$SRV/core/linux"
    cp -r "$ORIG/newer/core/linux" "$SRV/newer/core/linux"
    cp -r "$ORIG/old/core/linux" "$SRV/gh/core-linux-0.8.0-cd1"
    cp -r "$ORIG/new/core/linux" "$SRV/gh/core-linux-0.8.0-g5727040-cd1"
    ls "$ORIG" | tr '\n' ' '
    echo
}

# ---------------------------------------------------------------------------------------------
s1() {
    banner "1  Instalacion limpia: install.sh --from /dist con 0.8.0-cd1 (V0.8.0-linux)"
    use_data default
    state antes
    note "rechazos antes de instalar nada (install.sh no deja rastro)"
    run "$DIST/install.sh"
    expect_rc "sin --from ni release.env" 2
    run "$DIST/install.sh" --from http://ejemplo.org/dist
    expect_rc "http:// fuera de loopback" 1
    mkdir -p "$W/dist-bad"
    cp "$DIST"/crewdeck-*.tar.gz "$DIST/SHA256SUMS" "$W/dist-bad/"
    printf 'x' >> "$W"/dist-bad/crewdeck-*.tar.gz
    run "$DIST/install.sh" --from "$W/dist-bad"
    expect_rc "binario con SHA256 distinto del SHA256SUMS" 1
    expect "no se instalo nada" test ! -e /home/u/.local/bin
    note "instalacion"
    run "$DIST/install.sh" --from "$DIST"
    expect_rc "install.sh termina bien" 0
    state despues
    expect "current -> mole-0.8.0-cd1" link_is current mole-0.8.0-cd1
    expect "no hay previous" no_link previous
    run "$CRD" --version
    expect "--version muestra Mole 0.8.0 (ad94984)" grep -q 'Mole 0.8.0 (ad94984)' <<< "$OUT"
    crd doctor --json
    expect_rc "doctor sale con 0" 0
    expect_jq "doctor sin errores ni avisos" '.data.summary.error == 0 and .data.summary.warn == 0'
    run ls -A /home/u/.local/bin
    expect "nada en ~/.local/bin salvo crewdeck" test "$OUT" = crewdeck
}

s2() {
    banner "2  Actualizar a 0.8.0-g5727040-cd1 servido por $HTTP/core/linux/"
    state antes
    crd core update --from "$HTTP/core/linux/" --json
    expect_rc "core update" 0
    expect_jq "resultado updated, firma verificada, prueba de humo completa" \
        '.data.result=="updated" and .data.signature=="verified" and (.data.smoke|all(.))'
    state despues
    expect "current -> mole-0.8.0-g5727040-cd1" link_is current mole-0.8.0-g5727040-cd1
    expect "previous -> mole-0.8.0-cd1" link_is previous mole-0.8.0-cd1
    crd core status --json --from "$HTTP/core/linux/"
    expect_rc "core status" 0
    expect_jq "status refleja current, previous y que no hay nada mas nuevo" \
        '.data.installed.version=="0.8.0-g5727040-cd1" and .data.previous.version=="0.8.0-cd1" and .data.available.newer==false'
    crd status --json
    expect_rc "crewdeck status --json funciona" 0
    expect_jq "status con schema_version" '.schema_version==1'
}

s3() {
    banner "3  SHA256 corrupto: un byte del .tar.gz cambiado, SHA256SUMS sin tocar"
    local fp
    fp=$(fingerprint)
    state antes
    crd core update --from "$ORIG/s3-corrupt/core/linux/" --json
    expect_rc "core update" 6
    expect_jq "core_integrity_failed" '.error.kind=="core_integrity_failed"'
    state despues
    expect "current, previous y mole-* identicos" unchanged "$fp"
    expect ".staging vacio" staging_empty
}

s4() {
    banner "4  Firma (binario con clave publica de prueba): sin .minisig, otra clave, firma buena"
    local fp
    fp=$(fingerprint)
    state antes
    crd core update --from "$ORIG/s4-unsigned/core/linux/" --json
    expect_rc "sin SHA256SUMS.minisig" 6
    expect_jq "core_integrity_failed" '.error.kind=="core_integrity_failed"'
    crd core update --from "$ORIG/s4-wrongkey/core/linux/" --json
    expect_rc "firmado con otra clave" 6
    expect_jq "core_integrity_failed" '.error.kind=="core_integrity_failed"'
    expect "nada cambio" unchanged "$fp"
    note "firma buena, en un <datos> aparte para no mover current/previous de los demas escenarios"
    use_data "$W/xdg-s4"
    crd core update --from "$ORIG/newer/core/linux/" --json
    expect_rc "firma buena" 0
    expect_jq "firma verified" '.data.signature=="verified" and .data.to.version=="0.8.0-g5727040-cd2"'
    state despues
    use_data default

    if [ -x /art/bin ] || [ -d /art/bin ]; then
        note "binario SIN clave embebida (--bin): acepta un origen sin firma y lo dice; doctor avisa"
        mkdir -p "$W/unkeyed"
        tar -xzf /art/bin/crewdeck-*-linux-aarch64.tar.gz -C "$W/unkeyed" --strip-components=1
        local UK="$W/unkeyed/crewdeck"
        use_data "$W/xdg-s4b"
        run "$UK" core update --from "$ORIG/old-unsigned/core/linux/" --json
        expect_rc "origen sin firma con un binario sin clave" 0
        expect_jq "firma unsigned" '.data.signature=="unsigned"'
        run "$UK" doctor --json
        expect_rc "doctor avisa (codigo 8)" 8
        expect_jq "core_signature en warn" '.data.checks[]|select(.id=="core_signature")|.status=="warn"'
        use_data default
    fi
}

s5() {
    banner "5  Contrato incompatible (hashes y firma recalculados)"
    local fp
    fp=$(fingerprint)
    state antes
    crd core update --from "$ORIG/s5-schema/core/linux/" --json
    expect_rc "schema_compat.min = SCHEMA_VERSION + 1" 6
    expect_jq "core_incompatible con «actualiza crewdeck»" '.error.kind=="core_incompatible" and (.error.message|test("actualiza crewdeck"))'
    crd core update --from "$ORIG/s5-mincrewdeck/core/linux/" --json
    expect_rc "min_crewdeck mayor que la version" 6
    expect_jq "core_incompatible con «actualiza crewdeck»" '.error.kind=="core_incompatible" and (.error.message|test("actualiza crewdeck"))'
    state despues
    expect "nada cambio" unchanged "$fp"
}

s6() {
    banner "6  Falla la prueba de humo / paquete sin 0001-no-sudo.patch"
    local fp
    fp=$(fingerprint)
    state antes
    crd core update --from "$ORIG/s6-smoke/core/linux/" --json
    expect_rc "bin/status-go sale con 1" 6
    expect_jq "core_smoke_failed en el paso status_json" '.error.kind=="core_smoke_failed" and (.error.message|test("status_json"))'
    expect "el arbol nuevo no se queda" test ! -e "$DATA/mole-0.8.0-g5727040-cd2"
    crd core update --from "$ORIG/s6-nopatch/core/linux/" --json
    expect_rc "sin el parche obligatorio" 6
    expect_jq "core_integrity_failed (parche obligatorio)" '.error.kind=="core_integrity_failed" and (.error.message|test("parche obligatorio"))'
    state despues
    expect "nada cambio" unchanged "$fp"
    expect ".staging vacio" staging_empty
}

s7() {
    banner "7  Archivo inseguro: ../fuera, ruta absoluta y enlace simbolico"
    local fp name
    fp=$(fingerprint)
    state antes
    for name in s7-dotdot s7-absolute s7-symlink; do
        crd core update --from "$ORIG/$name/core/linux/" --json
        expect_rc "$name" 6
        expect_jq "core_integrity_failed" '.error.kind=="core_integrity_failed"'
    done
    state despues
    expect "nada cambio en <datos>" unchanged "$fp"
    expect "nada fuera de .staging (../fuera-de-staging)" test -z "$(find /home/u /tmp -name fuera-de-staging 2> /dev/null)"
    expect "nada fuera de .staging (ruta absoluta)" test ! -e /tmp/crewdeck-s7-absoluta
    expect ".staging vacio" staging_empty
}

s8() {
    banner "8  Rollback"
    state antes
    crd core rollback --json
    expect_rc "rollback tras 2" 0
    expect_jq "current vuelve a 0.8.0-cd1" '.data.to.version=="0.8.0-cd1" and .data.from.version=="0.8.0-g5727040-cd1"'
    expect "current -> mole-0.8.0-cd1" link_is current mole-0.8.0-cd1
    expect "previous -> mole-0.8.0-g5727040-cd1" link_is previous mole-0.8.0-g5727040-cd1
    crd core rollback --json
    expect_rc "segundo rollback" 0
    expect_jq "vuelve a g5727040" '.data.to.version=="0.8.0-g5727040-cd1"'
    expect "current -> mole-0.8.0-g5727040-cd1" link_is current mole-0.8.0-g5727040-cd1
    state despues

    note "tras 1 (solo hay una version): sin previous"
    use_data "$W/xdg-s8"
    crd core update --from "$FOLDER_OLD" --json
    expect_rc "instalacion limpia" 0
    state antes
    crd core rollback --json
    expect_rc "rollback sin previous" 7
    expect_jq "core_no_previous" '.error.kind=="core_no_previous"'
    state despues
    use_data default

    note "previous alterado: rollback no cambia nada"
    cp -p "$DATA/mole-0.8.0-cd1/LICENSE" "$W/LICENSE.bak"
    printf 'alterado\n' >> "$DATA/mole-0.8.0-cd1/LICENSE"
    local fp
    fp=$(fingerprint)
    state antes
    crd core rollback --json
    expect_rc "rollback con previous alterado" 6
    expect_jq "core_integrity_failed" '.error.kind=="core_integrity_failed"'
    state despues
    expect "nada cambio" unchanged "$fp"
    cp -p "$W/LICENSE.bak" "$DATA/mole-0.8.0-cd1/LICENSE"
}

s9() {
    banner "9  doctor sano y roto"
    crd doctor --json
    expect_rc "doctor sano (tras 2)" 0
    expect_jq "sin avisos ni errores" '.data.summary.error==0 and .data.summary.warn==0'

    note "un fichero de current modificado"
    cp -p "$DATA/current/LICENSE" "$W/LICENSE.cur"
    printf 'x\n' >> "$DATA/current/LICENSE"
    crd doctor --json
    expect_rc "doctor con un fichero modificado" 9
    expect_jq "core_integrity en error" '.data.checks[]|select(.id=="core_integrity")|.status=="error"'
    cp -p "$W/LICENSE.cur" "$DATA/current/LICENSE"

    note "libexec/nosudo/sudo borrado"
    rm -f "$DATA/libexec/nosudo/sudo"
    crd doctor --json
    expect_rc "doctor sin el sudo falso" 9
    expect_jq "nosudo_shim en error con pista --reinstall" '.data.checks[]|select(.id=="nosudo_shim")|.status=="error" and (.hint|test("--reinstall"))'
    crd core update --reinstall --from "$HTTP/core/linux/" --json
    expect_rc "core update --reinstall lo repara" 0
    crd doctor --json
    expect_rc "doctor otra vez sano" 0

    note "config.toml invalido"
    mkdir -p /home/u/.config/crewdeck
    printf 'profile = "nope"\n' > /home/u/.config/crewdeck/config.toml
    crd doctor --json
    expect_rc "doctor con config invalida" 9
    expect_jq "config en error" '.data.checks[]|select(.id=="config")|.status=="error"'
    rm -f /home/u/.config/crewdeck/config.toml

    note "--online con un paquete mas nuevo en el origen (0.8.0-g5727040-cd2)"
    crd doctor --online --from "$ORIG/newer/core/linux/" --json
    expect_rc "doctor --online con version mas nueva" 8
    expect_jq "core_update_available en warn" '.data.checks[]|select(.id=="core_update_available")|.status=="warn"'
    crd doctor --online --from "$HTTP/core/linux/" --json
    expect_rc "doctor --online al dia" 0
}

glog() { grep -c "\"port\": $1" /tmp/ghmock.log; }

s10() {
    banner "10  GitHub simulado (CREWDECK_GITHUB_API=http://127.0.0.1:8001, github:prueba/crewdeck)"
    export CREWDECK_GITHUB_API=http://127.0.0.1:8001
    use_data "$W/xdg-gh"
    crd core update --from "$FOLDER_OLD" --json
    expect_rc "instalacion de partida (0.8.0-cd1, carpeta)" 0
    state antes
    : > /tmp/ghmock.log

    export CREWDECK_GITHUB_TOKEN=$TOKEN
    crd core status --json --from github:prueba/crewdeck
    expect_rc "core status con token" 0
    expect_jq "status ve la release nueva" '.data.available.version=="0.8.0-g5727040-cd1" and .data.available.newer==true and .data.source.kind=="github"'
    crd core update --json --from github:prueba/crewdeck
    expect_rc "core update desde github:" 0
    expect_jq "update instala la nueva" '.data.to.version=="0.8.0-g5727040-cd1" and .data.signature=="verified"'
    state despues
    unset CREWDECK_GITHUB_TOKEN
    expect "peticiones a la API (127.0.0.1:8001) registradas" test "$(glog 8001)" -gt 1
    expect "peticiones a los assets (localhost:8000) registradas" test "$(grep -c '"path": "/gh/' /tmp/ghmock.log)" -gt 1
    expect "Authorization en TODAS las peticiones a 8001" test "$(grep '"port": 8001' /tmp/ghmock.log | grep -vc "\"authorization\": \"Bearer $TOKEN\"")" -eq 0
    expect "Authorization en NINGUNA peticion a localhost:8000" test "$(grep '"port": 8000' /tmp/ghmock.log | grep -vc '"authorization": null')" -eq 0
    expect "el token no aparece en ninguna salida de crewdeck" test "$(grep -c "$TOKEN" "$ALL_OUT")" -eq 0
    note "registro del simulador (peticiones y cabeceras):"
    sed 's/^/  | /' /tmp/ghmock.log | head -30

    note "token en ~/.config/crewdeck/github-token con permisos 644: no se usa ni se envia nada"
    mkdir -p /home/u/.config/crewdeck
    printf '%s\n' "$TOKEN" > /home/u/.config/crewdeck/github-token
    chmod 644 /home/u/.config/crewdeck/github-token
    : > /tmp/ghmock.log
    local fp
    fp=$(fingerprint)
    crd core update --json --from github:prueba/crewdeck --reinstall
    expect_rc "token con permisos abiertos" 7
    expect_jq "core_credentials_invalid" '.error.kind=="core_credentials_invalid"'
    expect "no se envio ninguna peticion" test "$(wc -l < /tmp/ghmock.log)" -eq 0
    expect "nada cambio" unchanged "$fp"
    crd doctor --json
    expect_jq "doctor marca github_token en error sin mostrar el valor" '.data.checks[]|select(.id=="github_token")|.status=="error"'
    chmod 600 /home/u/.config/crewdeck/github-token
    crd core status --json --from github:prueba/crewdeck
    expect_rc "con permisos 600 el fichero se usa" 0
    expect "se envio Authorization desde el fichero" grep -q "\"authorization\": \"Bearer $TOKEN\"" /tmp/ghmock.log
    rm -f /home/u/.config/crewdeck/github-token

    note "respuesta 403 de limite de la API"
    crd core update --json --from github:limitado/crewdeck
    expect_rc "403 por limite" 7
    expect_jq "core_source_unavailable con la hora de reinicio" '.error.kind=="core_source_unavailable" and (.error.message|test("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z"))'
    expect "el token no aparece en ninguna salida de crewdeck" test "$(grep -c "$TOKEN" "$ALL_OUT")" -eq 0
    unset CREWDECK_GITHUB_API
    use_data default
}

s11() {
    banner "11  Concurrencia y corte"
    use_data "$W/xdg-s11"
    crd core update --from "$FOLDER_OLD" --json
    expect_rc "instalacion de partida" 0
    state antes
    note "dos core update a la vez: el segundo sale con core_busy"
    "$CRD" core update --from "$HTTP/slow/core/linux/" --json < /dev/null > /tmp/a.out 2> /tmp/a.err &
    local pid=$!
    sleep 0.4
    crd core update --from "$HTTP/core/linux/" --json
    expect_rc "segundo core update" 7
    expect_jq "core_busy" '.error.kind=="core_busy"'
    wait "$pid"
    local arc=$?
    printf '  primer core update: codigo %s\n' "$arc"
    if [ "$arc" = 0 ] && jq -e '.data.result=="updated"' /tmp/a.out > /dev/null; then pass "el primero termina bien (updated)"; else fail "el primero termina bien (updated)"; fi
    state despues

    note "kill -9 durante la descarga (servidor lento)"
    use_data "$W/xdg-s11b"
    crd core update --from "$FOLDER_OLD" --json
    expect_rc "instalacion de partida" 0
    state antes
    local fp
    fp=$(fingerprint)
    "$CRD" core update --from "$HTTP/slow/newer/core/linux/" --json < /dev/null > /tmp/b.out 2> /tmp/b.err &
    pid=$!
    sleep 3
    kill -9 "$pid" 2> /dev/null
    wait "$pid" 2> /dev/null
    printf '  proceso cortado con kill -9 (pid %s)\n' "$pid"
    state tras-el-corte
    expect "current y previous intactos" link_is current mole-0.8.0-cd1
    expect "no hay previous" no_link previous
    expect "quedan restos en .staging (la operacion no termino)" test -n "$(ls -A "$DATA/.staging")"
    crd doctor --json
    expect_jq "doctor avisa de los restos (data_dir en warn)" '.data.checks[]|select(.id=="data_dir")|.status=="warn"'
    crd core update --from "$HTTP/newer/core/linux/" --json
    expect_rc "nueva ejecucion" 0
    expect_jq "instala cd2" '.data.to.version=="0.8.0-g5727040-cd2"'
    state despues
    expect ".staging limpio" staging_empty
    use_data default
}

# ---------------------------------------------------------------------------------------------
root_phase() {
    banner "12a  Como root (P-10): crewdeck core update e install.sh se niegan"
    use_data default
    note "id: $(id -u) ($(id -un))"
    run "$CRD" core update --json --from "$HTTP/core/linux/"
    expect_rc "core update como root" 2
    expect_jq "run_as_root" '.error.kind=="run_as_root"'
    run "$DIST/install.sh" --from "$DIST"
    expect_rc "install.sh como root" 2
}

u2() {
    banner "12b  install.sh --uninstall (crewdeck, <datos> y crd solo si era su enlace) y --alias"
    use_data default
    ln -s crewdeck /home/u/.local/bin/crd
    state antes
    run ls -l /home/u/.local/bin
    run "$DIST/install.sh" --uninstall
    expect_rc "install.sh --uninstall" 0
    state despues
    expect "<datos> eliminado" test ! -e "$DEFAULT_DATA"
    expect "$HOME/.local/bin/crewdeck eliminado" test ! -e /home/u/.local/bin/crewdeck
    expect "crd (su enlace) eliminado" test ! -L /home/u/.local/bin/crd

    note "instalacion limpia con --alias y desinstalacion en un <datos> aparte (XDG_DATA_HOME)"
    use_data "$W/xdg-s12"
    run "$DIST/install.sh" --from "$DIST" --alias --no-alias
    expect_rc "install.sh --alias (el ultimo gana: --no-alias)" 0
    expect "sin crd" test ! -e /home/u/.local/bin/crd
    run "$DIST/install.sh" --from "$DIST" --alias
    expect_rc "install.sh --alias" 0
    expect "crd -> crewdeck" test "$(readlink /home/u/.local/bin/crd)" = crewdeck
    run "$DIST/install.sh" --uninstall
    expect "<datos> aparte eliminado" test ! -e "$DATA"
    expect "crd eliminado" test ! -L /home/u/.local/bin/crd

    note "origen HTTP (127.0.0.1) con curl: install.sh baja crewdeck y core update baja Mole"
    use_data "$W/xdg-s12http"
    run "$DIST/install.sh" --from "$HTTP"
    expect_rc "install.sh --from http://127.0.0.1:8000" 0
    expect "current -> mole-0.8.0-g5727040-cd1 (el que sirve $HTTP/core/linux/)" link_is current mole-0.8.0-g5727040-cd1
    run "$DIST/install.sh" --uninstall

    note "un crd ajeno no se toca"
    printf '#!/bin/sh\necho ajeno\n' > /home/u/.local/bin/crd
    chmod 755 /home/u/.local/bin/crd
    run "$DIST/install.sh" --from "$DIST" --alias
    expect_rc "install.sh --alias con un crd ajeno" 0
    expect "el crd ajeno sigue ahi" grep -q ajeno /home/u/.local/bin/crd
    run "$DIST/install.sh" --uninstall
    expect "el crd ajeno sigue tras --uninstall" grep -q ajeno /home/u/.local/bin/crd
    rm -f /home/u/.local/bin/crd

    note "--purge-config borra tambien ~/.config/crewdeck"
    mkdir -p /home/u/.config/crewdeck
    printf 'profile = "cli"\n' > /home/u/.config/crewdeck/config.toml
    run "$DIST/install.sh" --uninstall
    expect "sin --purge-config la config se conserva" test -f /home/u/.config/crewdeck/config.toml
    run "$DIST/install.sh" --uninstall --purge-config
    expect "con --purge-config se borra" test ! -e /home/u/.config/crewdeck
    run "$DIST/install.sh" --purge-config
    expect_rc "--purge-config sin --uninstall es un error de uso" 2
    use_data default

    banner "12c  /tmp/sudo.calls tras los escenarios 1 a 12"
    run cat /tmp/sudo.calls
    expect "/tmp/sudo.calls vacio" test ! -s /tmp/sudo.calls
}

case "${1:-}" in
    prep) prep ;;
    u1) s1; s2; s3; s4; s5; s6; s7; s8; s9; s10; s11 ;;
    root) root_phase ;;
    u2) u2 ;;
    *) echo "uso: scenarios.sh prep|u1|root|u2" >&2; exit 2 ;;
esac
