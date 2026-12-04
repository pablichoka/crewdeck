#!/usr/bin/env bash
# update-mole.sh: ciclo de actualizacion de Mole para Crewdeck (plan v4, P-13, seccion 10).
# Mole se actualiza en el Mac de desarrollo SOLO con este script, nunca con `mo update`. Prepara un
# candidato completo sin tocar vendor/, las muestras vigentes ni el codigo; `accept` es lo unico que
# escribe en vendor/ y solo lo ejecuta una persona.
#
#   scripts/update-mole.sh check
#   scripts/update-mole.sh <linux|macos> [<ref>] [--quick] [--patches <dir>] [--build-rev <N>]
#   scripts/update-mole.sh accept <linux|macos> <ref> [--allow-untagged] [--yes]
#   scripts/update-mole.sh patches [<tag>]
#
# <ref>: tag, rama (`linux` o `main`) o commit; sin ref, el ultimo tag del SO.
# --quick: solo Debian arm64 (sin Arch x86_64 emulado).
# --patches <dir>: otra serie de parches (para reintentar tras resolver un conflicto).
# --build-rev <N>: numero de `-cd<N>` del paquete (por defecto 1; 2 si el commit es el mismo del lock).
# --yes: solo para pruebas en una copia del repo.
# patches: prueba la serie de patches/macos/ (la que `crewdeck core update` aplica en el cliente) contra
#   la release oficial <tag> (por defecto la ultima) en target/update-mole/patches-<tag>/; sale con 20
#   si un parche no aplica y explica como regenerarlo.
#
# Escribe solo en target/update-mole/** y en carpetas NUEVAS de contracts/samples/candidates/**
# (y, con `accept`, en vendor/mole.lock y vendor/patches/<so>/). No hace commit.
#
# Salida: 0 LISTO, 10 REVISAR (avisos), 20 PARCHE, 30 COMPILACION, 40 MAPEO, 50 SUDO, 2 USO.
# `check`: 0 sin nada nuevo, 10 con tags nuevos.
#
# Dependencias del host: bash >= 3.2, git, docker, jq, curl, sha256sum o shasum; en macOS, perl y script(1).

set -euo pipefail

SELF="${BASH_SOURCE[0]}"
SELF_DIR="$(cd "$(dirname "$SELF")" && pwd -P)"
REPO="$(cd "$SELF_DIR/.." && pwd -P)"
UM="$SELF_DIR/update-mole"
LOCKF="$REPO/vendor/mole.lock"
UMROOT="$REPO/target/update-mole"
SAMPLES_ROOT="$REPO/contracts/samples"
CACHE="$UMROOT/_cache"
# Codigo contra el que se prueba el mapeo (por defecto, el arbol de trabajo) y carpeta de destino de cargo.
CODE_SRC="${UPDATE_MOLE_CODE:-$REPO}"
CARGO_TARGET="${UPDATE_MOLE_CARGO_TARGET:-$CACHE/cargo-target}"

usage() {
    sed -n '2,/^$/p' "$SELF" | sed 's/^# \{0,1\}//' | head -30 >&2
    exit 2
}
die() { # <codigo> <mensaje...>
    local code="$1"
    shift
    echo "update-mole: $*" >&2
    exit "$code"
}
say() { echo "update-mole: $*" >&2; }

sha256_file() { # <fichero> -> hash
    if command -v sha256sum > /dev/null 2>&1; then sha256sum -- "$1" | cut -d' ' -f1; else shasum -a 256 -- "$1" | cut -d' ' -f1; fi
}
sums_check() { # <fichero de sumas> (se ejecuta en la carpeta de los ficheros)
    if command -v sha256sum > /dev/null 2>&1; then sha256sum -c "$1"; else shasum -a 256 -c "$1"; fi
}
abspath() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s/%s\n' "$PWD" "${1#./}" ;;
    esac
}
lock_get() { # <seccion|""> <clave> <fichero>
    awk -v sec="$1" -v key="$2" '
        /^[ \t]*#/ || /^[ \t]*$/ { next }
        /^[ \t]*\[/ { cur = $0; gsub(/[][ \t]/, "", cur); next }
        cur == sec {
            line = $0
            sub(/^[ \t]+/, "", line)
            if (index(line, key) == 1) {
                rest = substr(line, length(key) + 1)
                if (rest ~ /^[ \t]*=/) {
                    sub(/^[ \t]*=[ \t]*/, "", rest)
                    sub(/[ \t]+#.*$/, "", rest)
                    sub(/[ \t]+$/, "", rest)
                    gsub(/^"|"$/, "", rest)
                    print rest
                    exit
                }
            }
        }' "$3"
}
os_vars() { # <so> -> BRANCH y TAG_RE
    case "$1" in
        macos)
            BRANCH=main
            TAG_RE='^V[0-9]+\.[0-9]+\.[0-9]+$'
            ;;
        linux)
            BRANCH=linux
            TAG_RE='^V[0-9]+\.[0-9]+\.[0-9]+-linux$'
            ;;
        *) die 2 "SO desconocido: $1 (macos|linux)" ;;
    esac
}
need_tools() {
    local t
    for t in "$@"; do command -v "$t" > /dev/null 2>&1 || die 2 "falta $t en el host"; done
    command -v sha256sum > /dev/null 2>&1 || command -v shasum > /dev/null 2>&1 || die 2 "falta sha256sum o shasum en el host"
}
need_lock() {
    [ -f "$LOCKF" ] || die 2 "no existe $LOCKF (hay que ejecutarlo desde un repo de Crewdeck)"
    UPSTREAM="$(lock_get "" upstream "$LOCKF")"
    [ -n "$UPSTREAM" ] || die 2 "$LOCKF: falta upstream"
}

# =====================================================================================================
# check
# =====================================================================================================
tags_of() { # <regex> -> "<tag> <commit>" ordenados por version (los anotados, pelados a su commit)
    printf '%s\n' "$REFS" | awk -F'\t' '
        $2 ~ /^refs\/tags\// {
            n = $2; sub(/^refs\/tags\//, "", n)
            if (n ~ /\^\{\}$/) { sub(/\^\{\}$/, "", n); p[n] = $1 } else l[n] = $1
        }
        END { for (n in l) print n, (n in p ? p[n] : l[n]) }' | awk -v re="$1" '$1 ~ re' | sort -V -k1,1
}

check_os() { # <so>
    local os="$1" pin_ref pin_commit tags tip newer tiptag ledger_url ledger rows
    os_vars "$os"
    pin_ref="$(lock_get "$os" ref "$LOCKF")"
    pin_commit="$(lock_get "$os" commit "$LOCKF")"
    tags="$(tags_of "$TAG_RE")"
    tip="$(printf '%s\n' "$REFS" | awk -F'\t' -v b="refs/heads/$BRANCH" '$2 == b { print $1 }')"
    echo "== $os (rama $BRANCH) =="
    echo "  fijado:  $pin_ref (${pin_commit:0:7})"
    echo "  últimos tags: $(printf '%s\n' "$tags" | tail -3 | awk '{ printf "%s (%s)  ", $1, substr($2, 1, 7) }')"
    if printf '%s\n' "$tags" | awk -v p="$pin_ref" '$1 == p { f = 1 } END { exit !f }'; then
        newer="$(printf '%s\n' "$tags" | awk -v p="$pin_ref" 'f { print } $1 == p { f = 1 }')"
    else
        newer="$tags"
        echo "  (el ref fijado no es un tag de esta lista: se muestran todos)"
    fi
    if [ -n "$newer" ]; then
        NEWER=1
        echo "  tags nuevos:"
        printf '%s\n' "$newer" | awk '{ printf "    %s (%s)\n", $1, substr($2, 1, 7) }'
    else
        echo "  tags nuevos: ninguno (el ultimo es $(printf '%s\n' "$tags" | tail -1 | awk '{ print $1 }'))"
    fi
    tiptag="$(printf '%s\n' "$tags" | awk -v c="$tip" '$2 == c { print $1 }' | tail -1)"
    if [ "$tip" = "$pin_commit" ]; then
        echo "  punta de $BRANCH: ${tip:0:7} (= el commit fijado)"
    elif [ -n "$tiptag" ]; then
        echo "  punta de $BRANCH: ${tip:0:7} (= tag $tiptag)"
    else
        echo "  punta de $BRANCH: ${tip:0:7} (sin tag; distinta del commit fijado; se puede probar con: update-mole.sh $os $BRANCH)"
    fi
    if [ "$os" = linux ]; then
        case "$UPSTREAM" in
            https://github.com/*)
                ledger_url="https://raw.githubusercontent.com/${UPSTREAM#https://github.com/}/$BRANCH/docs/ledger.md"
                if ledger="$(curl -fsS --max-time 20 "$ledger_url" 2> /dev/null)"; then
                    rows="$(printf '%s\n' "$ledger" | awk '/^## Releases/ { f = 1; next } /^## / { f = 0 } f && /^\| `V/' | while IFS= read -r row; do
                        t="$(printf '%s\n' "$row" | sed -n 's/^| `\([^`]*\)`.*/\1/p')"
                        if [ -n "$t" ] && [ "$t" != "$pin_ref" ] && [ "$(printf '%s\n%s\n' "$pin_ref" "$t" | sort -V | tail -1)" = "$t" ]; then printf '%s\n' "$row" | cut -c1-200; fi
                    done)"
                    if [ -n "$rows" ]; then
                        echo "  ledger (docs/ledger.md, filas nuevas de «Releases»):"
                        printf '%s\n' "$rows" | sed 's/^/    /'
                    else
                        echo "  ledger: ninguna fila de release posterior a $pin_ref"
                    fi
                else
                    echo "  ledger: no disponible ($ledger_url)"
                fi
                ;;
        esac
    fi
    echo
}

cmd_check() {
    need_tools git curl
    need_lock
    REFS="$(git ls-remote "$UPSTREAM" refs/heads/main refs/heads/linux 'refs/tags/V*')" || die 2 "no se pudo leer $UPSTREAM"
    NEWER=0
    echo "upstream: $UPSTREAM"
    echo
    check_os macos
    check_os linux
    if [ "$NEWER" = 1 ]; then
        echo "hay tags nuevos: scripts/update-mole.sh <linux|macos> [<ref>]"
        echo "para los clientes macOS (crewdeck core update aplica patches/macos/ a la release oficial): scripts/update-mole.sh patches [<tag>]"
        exit 10
    fi
    echo "nada nuevo (solo lectura: no se ha escrito nada)"
}

# =====================================================================================================
# linux | macos: el ciclo
# =====================================================================================================
VERDICT=0
REASONS=""
FINAL=""
CAND=""
BODY=""
LAST_STEP="0"
rank() { case "$1" in 0) echo 0 ;; 10) echo 1 ;; 40) echo 2 ;; 30) echo 3 ;; 20) echo 4 ;; 50) echo 5 ;; *) echo 3 ;; esac; }
raise() { # <codigo> <motivo>
    [ "$(rank "$1")" -le "$(rank "$VERDICT")" ] || VERDICT="$1"
    REASONS="$REASONS- **$1**: $2
"
}
fatal() { # <codigo> <motivo>
    raise "$1" "$2"
    FINAL="$1"
    echo "update-mole: $2" >&2
    exit "$1"
}
rpt() { printf '%s\n' "$*" >> "$BODY"; }
fence() { # lee de stdin y lo deja en un bloque de codigo
    {
        echo '```'
        cat
        echo '```'
        echo
    } >> "$BODY"
}
step() { # <n> <titulo>
    LAST_STEP="$1"
    rpt "## $1. $2"
    rpt
    say "== $1. $2"
}
verdict_name() {
    case "$1" in
        0) echo LISTO ;; 10) echo REVISAR ;; 20) echo PARCHE ;; 30) echo COMPILACIÓN ;; 40) echo MAPEO ;; 50) echo SUDO ;; 2) echo USO ;; *) echo "?" ;;
    esac
}

write_report() {
    local code="$1" r="$CAND/REPORT.md" next
    case "$code" in
        0) next="Se puede aceptar: \`scripts/update-mole.sh accept $OS ${USERREF:-<ref>}\` (pide confirmación; solo una persona)." ;;
        10) next="Revisar los avisos de arriba. Si se decide seguir: \`scripts/update-mole.sh accept $OS ${USERREF:-<ref>}\`." ;;
        20) next="Resolver el conflicto del parche (docs/update-mole.md, «Si un parche no aplica») y reintentar con \`--patches <dir>\` borrando antes este candidato." ;;
        30) next="Mirar \`logs/\` del candidato, corregir la causa y repetir borrando antes este candidato." ;;
        40) next="Ajustar \`core/src/backend/mole_map/\` y sus tests (decisión humana; subir \`schema_version\` solo si cambia el contrato publicado) y repetir." ;;
        50) next="No se acepta nunca así: una llamada a sudo o una guarda de \`mo update\` ausente exige un parche propio antes de aceptar." ;;
        *) next="-" ;;
    esac
    {
        echo "# Informe de actualización de Mole: $OS ${REFNAME:-?}"
        echo
        echo "- **Veredicto: $(verdict_name "$code") (código $code)**"
        echo "- Fecha: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "- Candidato: \`target/update-mole/$(basename "$CAND")/\`"
        echo "- Último paso alcanzado: $LAST_STEP de 7"
        echo "- Siguiente paso: $next"
        if [ -n "$REASONS" ]; then
            echo
            echo "Motivos del veredicto (manda el peor):"
            echo
            printf '%s' "$REASONS"
        fi
        echo
        cat "$BODY"
    } > "$r"
    echo "$code" > "$CAND/RESULT"
}

finish() {
    local rc=$?
    trap - EXIT
    [ -n "$CAND" ] && [ -f "$BODY" ] || exit "$rc"
    if [ -z "$FINAL" ]; then
        case "$rc" in
            0) FINAL="$VERDICT" ;;
            *)
                raise 30 "error interno del script (salida $rc) en el paso $LAST_STEP; ver la salida del terminal y logs/"
                FINAL=30
                ;;
        esac
    fi
    write_report "$FINAL"
    {
        echo
        echo "veredicto: $(verdict_name "$FINAL") ($FINAL)"
        echo "informe:   $CAND/REPORT.md"
    } >&2
    exit "$FINAL"
}

resolve_ref() { # <so> <ref|""> -> COMMIT, TAG, TAGGED, NEWREF, MOLE_VER, USERREF
    local os="$1" ref="$2" g="$CACHE/resolve-$1.git"
    os_vars "$os"
    mkdir -p "$CACHE"
    if [ -d "$g" ]; then
        say "actualizando el clon parcial $g"
        git -C "$g" fetch --quiet --force --tags origin "+refs/heads/*:refs/heads/*" > /dev/null 2>&1 || die 2 "no se pudo actualizar el clon parcial (¿red?)"
    else
        say "clon parcial de $UPSTREAM (solo commits y arboles)"
        git clone --quiet --bare --filter=blob:none "$UPSTREAM" "$g" || die 2 "no se pudo clonar $UPSTREAM"
    fi
    git -C "$g" cat-file -e "refs/heads/$BRANCH" 2> /dev/null || die 2 "$UPSTREAM no tiene la rama $BRANCH"
    if [ -z "$ref" ]; then
        ref="$(git -C "$g" tag --list 'V*' | grep -E "$TAG_RE" | sort -V | tail -1)"
        [ -n "$ref" ] || die 2 "no hay ningún tag de $os que cumpla $TAG_RE"
        say "sin <ref>: el último tag de $os es $ref"
    fi
    USERREF="$ref"
    if [ "$ref" = "$BRANCH" ]; then
        COMMIT="$(git -C "$g" rev-parse "refs/heads/$BRANCH^{commit}")"
    elif printf '%s\n' "$ref" | grep -Eq '^V[0-9]'; then
        printf '%s\n' "$ref" | grep -Eq "$TAG_RE" || die 2 "$ref no es un tag de $os (esperado $TAG_RE; los -windows y los de otro SO se ignoran)"
        COMMIT="$(git -C "$g" rev-parse -q --verify "refs/tags/$ref^{commit}")" || die 2 "el tag $ref no existe en $UPSTREAM"
    elif printf '%s\n' "$ref" | grep -Eq '^[0-9a-f]{7,40}$'; then
        COMMIT="$(git -C "$g" rev-parse -q --verify "$ref^{commit}")" || die 2 "el commit $ref no existe en $UPSTREAM"
    else
        die 2 "ref no valida: $ref (un tag $TAG_RE, la rama $BRANCH o un commit)"
    fi
    git -C "$g" merge-base --is-ancestor "$COMMIT" "refs/heads/$BRANCH" || die 2 "el commit ${COMMIT:0:7} no pertenece a la rama $BRANCH"
    TAG="$(git -C "$g" tag --points-at "$COMMIT" | grep -E "$TAG_RE" | sort -V | tail -1 || true)"
    if [ -n "$TAG" ]; then
        TAGGED=true
        NEWREF="$TAG"
        MOLE_VER="${TAG#V}"
        MOLE_VER="${MOLE_VER%-linux}"
    else
        TAGGED=false
        NEWREF="$BRANCH"
        if [ "$os" = linux ]; then
            MOLE_VER="$(git -C "$g" show "$COMMIT:VERSION" 2> /dev/null | tr -d '[:space:]')"
        else
            MOLE_VER="$(git -C "$g" show "$COMMIT:mole" 2> /dev/null | sed -n 's/^VERSION="\([0-9][0-9.]*\)".*/\1/p' | head -1)"
        fi
    fi
    printf '%s\n' "$MOLE_VER" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die 2 "no se pudo determinar la versión de Mole en ${COMMIT:0:7}: '$MOLE_VER'"
}

patch_class() { # <vigente> <nueva>: como cambio una parche regenerado
    local o="$1" n="$2"
    [ -f "$o" ] || {
        echo "nuevo (no está en la serie de partida)"
        return
    }
    strip() { sed -e '/^From [0-9a-f]\{40\} /d' -e '/^-- $/,$d' "$1"; }
    body() { awk '/^diff --git/ { f = 1 } f && /^[+-]/ && !/^(\+\+\+|---) /' "$1"; }
    if [ "$(strip "$o")" = "$(strip "$n")" ]; then
        echo "idéntico (salvo el hash de la cabecera From)"
    elif [ "$(body "$o")" = "$(body "$n")" ]; then
        echo "cambió solo el contexto (mismas líneas añadidas y quitadas)"
    else
        echo "cambió el contenido"
    fi
}

step_build() {
    local rc patchname clonepath
    step 2 "Parches, compilación y paquete"
    mkdir -p "$CAND/work" "$CAND/logs"
    say "scripts/build-mole.sh $OS (clona, aplica los parches con git am --3way, compila en Docker y empaqueta)"
    set +e
    BUILD_MOLE_WORK="$CAND/work" "$REPO/scripts/build-mole.sh" "$OS" --lock "$CAND/mole.lock.new" --patches "$PATCHES" \
        --out "$CAND/dist" --package --build-rev "$BUILDREV" --keep 2>&1 | tee "$CAND/logs/build-mole.log" >&2
    rc="${PIPESTATUS[0]}"
    set -e
    if [ "$rc" -eq 20 ]; then
        patchname="$(sed -n 's/^patch failed: //p' "$CAND/logs/build-mole.log" | head -1)"
        clonepath="$(sed -n 's/^clon con el git am a medias: //p' "$CAND/logs/build-mole.log" | head -1)"
        rpt "**Un parche no aplica: \`${patchname:-?}\`.**"
        rpt
        rpt "- Serie probada: \`$PATCHES\`"
        rpt "- Clon con el \`git am\` a medias: \`${clonepath:-?}\`"
        rpt "- Salida de git (últimas líneas de \`logs/build-mole.log\`):"
        rpt
        tail -25 "$CAND/logs/build-mole.log" | fence
        rpt "No se ha escrito nada fuera de \`target/update-mole/**\`. Para resolverlo: docs/update-mole.md, «Si un parche no aplica»."
        fatal 20 "el parche ${patchname:-?} no aplica sobre ${COMMIT:0:7}"
    elif [ "$rc" -ne 0 ]; then
        rpt "\`build-mole.sh\` salió con $rc. Últimas líneas de \`logs/build-mole.log\`:"
        rpt
        tail -30 "$CAND/logs/build-mole.log" | fence
        if [ "$rc" -eq 2 ]; then fatal 2 "build-mole.sh rechazó los datos (ver logs/build-mole.log)"; fi
        fatal 30 "falló la compilación o el empaquetado (build-mole.sh salió con $rc)"
    fi

    DISTD="$CAND/dist/core/$OS"
    ( cd "$DISTD" && sums_check SHA256SUMS > "$CAND/logs/sha256sum-c.log" 2>&1 ) || fatal 30 "SHA256SUMS del paquete no coincide con los ficheros"
    local m arch first=1
    PKG_ARCHES=""
    for m in "$DISTD"/mole-*."manifest.json"; do
        arch="$(jq -r .arch "$m")"
        PKG_ARCHES="$PKG_ARCHES $arch"
        if [ "$first" = 1 ]; then
            PKG_VER="$(jq -r .version "$m")"
            GO_USED="$(jq -r '.built_with.go + " en " + .built_with.image' "$m")"
            first=0
        fi
    done
    PKG_ARCHES="${PKG_ARCHES# }"
    [ "$(jq -r .mole.commit "$(ls "$DISTD"/mole-*.manifest.json | head -1)")" = "$COMMIT" ] || fatal 30 "el manifest no apunta al commit $COMMIT"

    # Parches regenerados: git format-patch del clon parcheado, con los nombres de la serie de partida.
    CLONE="$(ls -d "$CAND"/work/"$OS".*/mole-src | head -1)"
    mkdir -p "$CAND/patches.new"
    local names n i=0 sha class
    names="$(cd "$PATCHES" && ls | LC_ALL=C sort | grep -E '^[0-9]{4}-.*\.patch$' || true)"
    PATCH_ROWS=""
    for sha in $(git -C "$CLONE" rev-list --reverse "$COMMIT..HEAD"); do
        i=$((i + 1))
        n="$(printf '%s\n' "$names" | sed -n "${i}p")"
        [ -n "$n" ] || n="$(printf '%04d-extra.patch' "$i")"
        git -C "$CLONE" format-patch -1 --stdout --zero-commit --no-signature "$sha" > "$CAND/patches.new/$n"
        class="$(patch_class "$PATCHES/$n" "$CAND/patches.new/$n")"
        PATCH_ROWS="$PATCH_ROWS| \`$n\` | aplicado | $class | \`$(sha256_file "$CAND/patches.new/$n" | cut -c1-16)…\` |
"
    done
    [ "$i" -eq "$(printf '%s\n' "$names" | grep -c . || true)" ] || fatal 30 "se regeneraron $i parches y la serie tiene $(printf '%s\n' "$names" | grep -c .)"

    rpt "- Comando: \`scripts/build-mole.sh $OS --lock mole.lock.new --patches ${PATCHES#"$REPO"/} --out dist --package --build-rev $BUILDREV\` (sin firma: la firma real es humana, D-17)."
    rpt "- Go usado: \`$GO_USED\`."
    rpt "- Compilación y empaquetado: correctos. \`sha256sum -c SHA256SUMS\`: todos OK."
    rpt
    rpt "Parches (serie \`${PATCHES#"$REPO"/}\`, aplicados con \`git am --3way\` sobre \`${COMMIT:0:7}\`; regenerados con \`git format-patch\` en \`patches.new/\`):"
    rpt
    rpt "| Parche | Estado | Regenerado | sha256 (regenerado) |"
    rpt "|---|---|---|---|"
    printf '%s' "$PATCH_ROWS" >> "$BODY"
    rpt
    rpt "Paquete candidato (\`dist/core/$OS/\`, sin firmar):"
    rpt
    rpt "| Fichero | Arquitectura | Versión | sha256 | Bytes |"
    rpt "|---|---|---|---|---|"
    for m in "$DISTD"/mole-*."manifest.json"; do
        rpt "| \`$(jq -r .archive.name "$m")\` | $(jq -r .arch "$m") | \`$(jq -r .version "$m")\` | \`$(jq -r .archive.sha256 "$m")\` | $(jq -r .archive.size "$m") |"
    done
    rpt "| \`$(jq -r .source.name "$(ls "$DISTD"/mole-*.manifest.json | head -1)")\` | fuente (GPL) | | \`$(jq -r .source.sha256 "$(ls "$DISTD"/mole-*.manifest.json | head -1)")\` | |"
    rpt
    rpt "Cada manifest declara: formato 1, Mole $MOLE_VER (\`$NEWREF\`, \`${COMMIT:0:7}\`, tagged=$TAGGED), \`schema_compat\` $(jq -c .schema_compat "$(ls "$DISTD"/mole-*.manifest.json | head -1)"), \`min_crewdeck\` $(jq -r .min_crewdeck "$(ls "$DISTD"/mole-*.manifest.json | head -1)"), $(jq '.files|length' "$(ls "$DISTD"/mole-*.manifest.json | head -1)") ficheros."
    rpt
    rpt "\`SHA256SUMS\`:"
    rpt
    fence < "$DISTD/SHA256SUMS"

    # Desempaquetado: cada fichero contra el manifest (lo que hara \`crewdeck core update\`) y los arboles para las pruebas.
    UNP="$CAND/unpacked"
    mkdir -p "$UNP"
    for m in "$DISTD"/mole-*."manifest.json"; do
        arch="$(jq -r .arch "$m")"
        mkdir -p "$UNP/$arch"
        tar -xzf "$DISTD/$(jq -r .archive.name "$m")" -C "$UNP/$arch"
        jq -r '.files[] | "\(.sha256)  \(.path)"' "$m" > "$UNP/$arch/.sums"
        ( cd "$UNP/$arch/$(jq -r .root "$m")" && sums_check ../.sums > "$CAND/logs/unpack-$arch.log" 2>&1 ) || fatal 30 "el paquete $arch desempaquetado no coincide con su manifest"
        [ "$(find "$UNP/$arch/$(jq -r .root "$m")" -type f | wc -l | tr -d ' ')" = "$(jq '.files | length' "$m")" ] || fatal 30 "el paquete $arch trae ficheros que el manifest no lista"
    done
    rpt "Desempaquetado de cada arquitectura: los $(jq '.files|length' "$(ls "$DISTD"/mole-*.manifest.json | head -1)") ficheros coinciden con su \`manifest\` (sha256) y no sobra ninguno."
    rpt
}

# --- toma de muestras ---------------------------------------------------------------------------
step_samples_linux() {
    local specs spec distro platform image arch archive out rc
    step 3 "Muestras nuevas (Docker, usuario no root)"
    mkdir -p "$SAMPLES_CAND/linux"
    specs="debian-arm64:linux/arm64:debian:bookworm:aarch64:debian"
    [ "$QUICK" = 1 ] || specs="$specs arch-amd64:linux/amd64:archlinux:latest:x86_64:arch"
    SAMPLE_DISTROS=""
    for spec in $specs; do
        IFS=: read -r distro platform image tag arch kind <<< "$spec"
        archive="$(jq -r .archive.name "$DISTD/mole-$PKG_VER-linux-$arch.manifest.json")"
        out="$CAND/linux-out/$distro"
        mkdir -p "$out"
        say "$distro ($platform, $image:$tag): aprovisionar, desempaquetar y tomar muestras"
        set +e
        docker run --platform "$platform" -v "$DISTD":/pkg:ro -v "$UM":/um:ro -v "$out":/out \
            -e HOSTUID="$(id -u)" -e HOSTGID="$(id -g)" -e SAMPLE_TIMEOUT="${SAMPLE_TIMEOUT:-300}" --rm "$image:$tag" \
            bash /um/linux-container.sh "$kind" "$archive" "$PKG_VER" > "$CAND/logs/linux-$distro.log" 2>&1
        rc=$?
        set -e
        if [ "$rc" -ne 0 ]; then
            rpt "**$distro: el contenedor salió con $rc.** Últimas líneas de \`logs/linux-$distro.log\`:"
            rpt
            tail -25 "$CAND/logs/linux-$distro.log" | fence
            [ "$distro" != arch-amd64 ] || rpt "Si falla por la emulación: anotarlo y repetir con \`--quick\` (solo Debian arm64)."
            fatal 30 "$distro: falló el aprovisionamiento o la toma de muestras (salida $rc)"
        fi
        missing=""
        while IFS='|' read -r slug _; do
            case "$slug" in '' | '#'*) continue ;; esac
            [ -s "$out/samples/$slug/command.txt" ] || missing="$missing $slug"
        done < "$UM/samples.linux.txt"
        if [ -n "$missing" ]; then
            rpt "**$distro: faltan muestras:**$missing (ver \`logs/linux-$distro.log\`)."
            fatal 30 "$distro: no se pudieron tomar las muestras:$missing"
        fi
        mkdir -p "$SAMPLES_CAND/linux/$distro"
        cp -R "$out/samples/." "$SAMPLES_CAND/linux/$distro/"
        cp "$out/environment.txt" "$out/provision-flatpak.txt" "$SAMPLES_CAND/linux/$distro/" 2> /dev/null || true
        SAMPLE_DISTROS="$SAMPLE_DISTROS $distro"
    done
    SAMPLE_DISTROS="${SAMPLE_DISTROS# }"
    write_samples_readme
    rpt "Muestras en \`contracts/samples/candidates/$(basename "$SAMPLES_CAND")/linux/\` (carpeta nueva; las vigentes no se tocan), con la misma estructura y lista de comandos que las vigentes (\`scripts/update-mole/samples.linux.txt\`):"
    rpt
    for spec in $SAMPLE_DISTROS; do
        rpt "- \`$spec\`: $(find "$SAMPLES_CAND/linux/$spec" -type f | wc -l | tr -d ' ') ficheros, $(ls "$SAMPLES_CAND/linux/$spec" | grep -c . ) carpetas; Mole: $(grep -m1 . "$CAND/linux-out/$spec/version.txt")"
    done
    [ "$QUICK" = 0 ] || rpt "- \`--quick\`: sin Arch x86_64."
    rpt
    rpt "Aprovisionamiento de la imagen (solo dentro del contenedor desechable, como root): apt-get/pacman/flatpak con sus opciones de confirmación automática, igual que el bloque de verificación del plan; Mole nunca las recibe y todas sus órdenes salen de un usuario no root."
    rpt
}

step_samples_macos() {
    local arch=aarch64 root
    step 3 "Muestras nuevas (en el Mac, solo lectura)"
    if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
        rpt "**pendiente**: este host no es un Mac arm64; el paquete macOS solo existe para aarch64."
        MAC_SAMPLES=pendiente
        return 0
    fi
    root="$UNP/$arch/$(jq -r .root "$DISTD/mole-$PKG_VER-macos-$arch.manifest.json")"
    MAC_TREE="$root"
    MAC_SHIM="$CAND/macos-shim"
    mkdir -p "$MAC_SHIM" "$SAMPLES_CAND/macos"
    # el `sudo` falso de P-08 (core/src/backend/nosudo.rs), con una linea mas que anota la llamada
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nprintf '"'"'crewdeck: sudo bloqueado\\n'"'"' >&2\nexit 1\n' "$CAND/logs/macos-sudo.calls" > "$MAC_SHIM/sudo"
    chmod 755 "$MAC_SHIM/sudo"
    : > "$CAND/logs/macos-sudo.calls"
    say "tomando las muestras con el mo del paquete desempaquetado (tardan unos 10 minutos)"
    "$UM/mac-samples.sh" "$root" "$SAMPLES_CAND/macos" "$MAC_SHIM" "$UM/samples.macos.txt" 2> "$CAND/logs/macos-samples.log" || fatal 30 "falló la toma de muestras en el Mac (ver logs/macos-samples.log)"
    cat "$CAND/logs/macos-samples.log" >&2
    write_samples_readme
    MAC_SAMPLES=ok
    rpt "Muestras tomadas en este Mac con el \`mo\` del paquete desempaquetado (\`mole-$PKG_VER-macos-aarch64\`), solo \`--dry-run\`, \`--json\` de lectura y \`--list\`, con \`MO_NO_OPLOG=1\` y el \`sudo\` falso de P-08 delante. Carpeta nueva \`contracts/samples/candidates/$(basename "$SAMPLES_CAND")/macos/\`:"
    rpt
    fence < "$CAND/logs/macos-samples.log"
    rpt "**Datos personales:** son el estado real de este Mac (usuario, host, IP, apps); no se anonimizan. Revisarlas antes de versionarlas o publicarlas."
    rpt
}

write_samples_readme() {
    {
        echo "# Muestras candidatas: $OS $MOLE_VER (+$C7)"
        echo
        echo "Generadas por \`scripts/update-mole.sh $OS ${USERREF}\` el $(date -u +%Y-%m-%d). NO son las vigentes: no se promueven solas."
        echo "Mole \`$NEWREF\` (\`$COMMIT\`), paquete \`$PKG_VER\`. Misma convención de nombres que \`contracts/samples/$OS/\` (ver su README o docs/recon)."
        echo "El informe y el resto del candidato están en \`target/update-mole/$(basename "$CAND")/\`."
    } > "$SAMPLES_CAND/README.md"
}

step_diff() {
    local out rc
    step 4 "Diff de esquema (vigentes frente a candidatas)"
    if [ ! -d "$SAMPLES_CAND/$OS" ]; then
        rpt "pendiente: no hay muestras candidatas de $OS."
        rpt
        return 0
    fi
    set +e
    out="$(SAME_COMMIT="$([ "$COMMIT" = "$OLD_COMMIT" ] && echo 1 || echo 0)" "$UM/schema-diff.sh" "$SAMPLES_ROOT" "$SAMPLES_CAND" "$OS" 2>&1)"
    rc=$?
    set -e
    printf '%s\n' "$out" > "$CAND/logs/schema-diff.log"
    DIFF_SUMMARY="$(printf '%s\n' "$out" | grep '^RESUMEN' || true)"
    if [ "$rc" -eq 0 ] && ! printf '%s\n' "$out" | grep -q '^INFO'; then
        rpt "Diff vacío: ningún campo quitado, nuevo ni cambiado de tipo. ${DIFF_SUMMARY}"
    else
        printf '%s\n' "$out" | fence
    fi
    if [ "$rc" -ne 0 ]; then raise 10 "AVISO de esquema: campos quitados o con otro tipo; puede romper el mapeo (ver el paso 4)"; fi
    rpt "Ajustar el mapeo y subir \`schema_version\` es decisión humana: el script solo avisa."
    rpt
}

step_watch() {
    local out rc old_commit
    step 5 "Vigilancia"
    old_commit="$(lock_get "$OS" commit "$LOCKF")"
    set +e
    out="$("$UM/watch.sh" "$OS" "$CLONE" "$old_commit" "$COMMIT" "$OLD_REF" 2>&1)"
    rc=$?
    set -e
    printf '%s\n' "$out" > "$CAND/logs/watch.log"
    printf '%s\n' "$out" >> "$BODY"
    rpt
    case "$rc" in
        0) ;;
        10) raise 10 "vigilancia: commits en productores de datos, líneas nuevas con sudo o filas nuevas del ledger (paso 5)" ;;
        50) raise 50 "falta la guarda de \`mo update\` (paso 5)" ;;
        *) raise 30 "watch.sh falló con $rc" ;;
    esac
}

step_tests() {
    local log rc passed failed
    step 6 "Tests"
    # --- mapeo
    mkdir -p "$CAND/samples-test" "$CACHE/cargo-home" "$CARGO_TARGET"
    for o in linux macos; do
        if [ "$o" = "$OS" ] && [ -d "$SAMPLES_CAND/$o" ]; then cp -R "$SAMPLES_CAND/$o" "$CAND/samples-test/$o"; else cp -R "$SAMPLES_ROOT/$o" "$CAND/samples-test/$o"; fi
    done
    # El mapeo espera que `uninstall --list` de macOS tenga una muestra en frio (tamanos `--`). En un Mac con la
    # cache de Mole caliente no hay forma de tomarla sin escribir en ~/.cache/mole: se usa la vigente y se dice.
    COLD_NOTE=""
    if [ "$OS" = macos ] && [ -f "$SAMPLES_CAND/macos/uninstall-list.notty.stdout" ] && ! grep -q '"size": "--"' "$SAMPLES_CAND/macos/uninstall-list.notty.stdout" \
        && grep -q '"size": "--"' "$SAMPLES_ROOT/macos/uninstall-list.notty.stdout"; then
        cp "$SAMPLES_ROOT/macos/uninstall-list.notty."* "$CAND/samples-test/macos/"
        COLD_NOTE="La cache de Mole de este Mac está caliente: la muestra candidata de \`uninstall --list\` no tiene tamaños \`--\` (lista en frío), que el test de mapeo exige. Para el test se ha usado la muestra en frío **vigente** (\`contracts/samples/macos/uninstall-list.notty.*\`); la candidata queda como \`uninstall-list\` en la carpeta de candidatas."
    fi

    log="$CAND/logs/mapping.log"
    say "tests de mapeo en Docker (rust:1-bookworm) con CREWDECK_SAMPLES=samples-test"
    set +e
    docker run --user "$(id -u):$(id -g)" -e HOME=/tmp -e CARGO_HOME=/cargo-home -e CARGO_TARGET_DIR=/cargo-target \
        -e CREWDECK_SAMPLES=/samples -v "$CODE_SRC":/src:ro -w /src -v "$CACHE/cargo-home":/cargo-home \
        -v "$CARGO_TARGET":/cargo-target -v "$CAND/samples-test":/samples:ro --rm rust:1-bookworm \
        cargo test --locked -p crewdeck-core --test mole_map > "$log" 2>&1
    rc=$?
    set -e
    passed="$(sed -n 's/^test result: ok\. \([0-9]*\) passed.*/\1/p' "$log" | tail -1)"
    failed="$(sed -n 's/^test result: FAILED\. [0-9]* passed; \([0-9]*\) failed.*/\1/p' "$log" | tail -1)"
    rpt "### Mapeo (\`cargo test -p crewdeck-core --test mole_map\`, \`CREWDECK_SAMPLES\` = muestras candidatas de $OS + vigentes del otro SO)"
    rpt
    [ -z "$COLD_NOTE" ] || {
        rpt "$COLD_NOTE"
        rpt
    }
    if [ "$rc" -eq 0 ] && [ -n "$passed" ]; then
        rpt "Correcto: $passed tests pasan."
    elif [ -n "$failed" ] || grep -q '^test result: FAILED' "$log"; then
        rpt "**Fallan $failed tests** con las muestras nuevas (salida 40). Fallos:"
        rpt
        grep -E '^(test .* FAILED|---- .* stdout ----|thread .* panicked|  left:|  right:|.*falta la muestra)' "$log" | head -30 | fence
        raise 40 "los tests de mapeo fallan con las muestras candidatas (ver logs/mapping.log)"
    else
        rpt "**No se pudieron ejecutar los tests de mapeo** (salida $rc). Últimas líneas:"
        rpt
        tail -20 "$log" | fence
        raise 30 "no se pudieron ejecutar los tests de mapeo (ver logs/mapping.log)"
    fi
    rpt

    if [ "$OS" = linux ]; then
        step_tests_linux
    else
        step_tests_macos
    fi
}

step_tests_linux() {
    local f="$CAND/linux-out/debian-arm64/result.env" v
    rpt "### No escalada (Debian arm64, usuario no root con sudo NOPASSWD y registrador)"
    rpt
    if [ ! -f "$f" ]; then
        rpt "**No se obtuvo el resultado** (\`$f\` no existe)."
        raise 30 "falta el resultado de la prueba de no escalada"
    else
        # shellcheck disable=SC1090
        . "$f"
        rpt "- \`sudo -n true\` como \`u\`: $([ "$NOPASSWD_OK" = 1 ] && echo 'funciona (NOPASSWD: Mole podría escalar)' || echo 'NO funciona: la prueba no demuestra nada')."
        rpt "- **A.** \`sudo\` falso de P-08 en el \`PATH\` + \`MOLE_NO_SUDO=1\` (como ejecuta crewdeck): \`mo clean\` real y \`mo uninstall --yes xterm\` dejan \`/tmp/sudo.calls\` con **$NOESC_A_REAL** llamadas (el falso anotó $NOESC_A_FAKE sondeos bloqueados)."
        rpt "- **B.** solo \`MOLE_NO_SUDO=1\` (el parche, sin el falso): **$NOESC_B_REAL** llamadas."
        rpt "- **C.** solo el \`sudo\` falso: **$NOESC_C_REAL** llamadas al sudo real ($NOESC_C_FAKE bloqueadas por el falso)."
        rpt "- **D. control** sin variable ni falso: **$NOESC_D_REAL** llamadas al sudo real (el parche es lo que bloquea)."
        rpt "- Mensajes de Mole con el bloqueo (A): \`skipped without sudo\` $([ "$NOESC_MSG_SKIPPED" = 1 ] && echo sí || echo no); \`Needs admin access\` $([ "$NOESC_MSG_ADMIN" = 1 ] && echo sí || echo no)."
        rpt "- Transcripción completa: \`noescalation.txt\` en el candidato (\`linux-out/debian-arm64/\`)."
        rpt
        if [ "$NOPASSWD_OK" != 1 ]; then raise 30 "la prueba de no escalada no pudo comprobar que sudo funcionaría"; fi
        if [ "$NOESC_A_REAL" != 0 ] || [ "$NOESC_B_REAL" != 0 ] || [ "$NOESC_C_REAL" != 0 ]; then
            raise 50 "se registraron llamadas a sudo con el bloqueo activo (A=$NOESC_A_REAL, B=$NOESC_B_REAL, C=$NOESC_C_REAL)"
        fi
        if [ "$NOESC_D_REAL" = 0 ]; then raise 10 "el control sin bloqueo no registró llamadas a sudo: la prueba de no escalada no demuestra que el parche muerda"; fi
    fi

    # --- mo update inerte (sin red)
    rpt "### \`mo update\` y \`mo update --nightly\` inertes (contenedor sin red, árbol de Crewdeck)"
    rpt
    v="$CAND/linux-out/inert"
    mkdir -p "$v"
    set +e
    docker run --platform linux/arm64 --network none -v "$UNP/aarch64/$(jq -r .root "$DISTD/mole-$PKG_VER-linux-aarch64.manifest.json")":/tree:ro \
        -v "$UM":/um:ro -v "$v":/out -e HOSTUID="$(id -u)" -e HOSTGID="$(id -g)" --rm debian:bookworm bash /um/inert-test.sh linux > "$CAND/logs/inert-linux.log" 2>&1
    set -e
    if [ ! -f "$v/result.env" ]; then
        rpt "**No se obtuvo el resultado** (ver \`logs/inert-linux.log\`)."
        raise 30 "falló la prueba de update inerte"
    else
        # shellcheck disable=SC1090
        . "$v/result.env"
        rpt "- \`mo update\`: salida $INERT_UPDATE_RC, $INERT_UPDATE_ATTEMPTS intentos de curl/wget/git/go/sudo."
        rpt "- \`mo update --force\`: salida $INERT_FORCE_RC, $INERT_FORCE_ATTEMPTS intentos."
        rpt "- \`mo update --nightly\`: salida $INERT_NIGHTLY_RC, $INERT_NIGHTLY_ATTEMPTS intentos."
        rpt "- Diferencias en todo \`\$HOME\` antes y después: $([ "$INERT_HOME_DIFF" = 0 ] && echo ninguna || echo '**HAY**')."
        rpt "- Transcripción: \`linux-out/inert/inert.txt\`."
        rpt
        if [ "$INERT_UPDATE_RC" = 0 ] || [ "$INERT_NIGHTLY_RC" = 0 ] || [ "$INERT_UPDATE_ATTEMPTS" != 0 ] || [ "$INERT_NIGHTLY_ATTEMPTS" != 0 ] || [ "$INERT_HOME_DIFF" != 0 ]; then
            raise 50 "mo update no queda inerte desde el árbol de Crewdeck (H-22, H-34)"
        fi
    fi
    step_6b
}

step_6b() {
    local musl="$REPO/target/musl/aarch64-unknown-linux-musl/release/crewdeck" old rc
    rpt "### 6b. \`crewdeck core update --from <candidato>\` sobre una instalación del paquete vigente, y \`crewdeck doctor\`"
    rpt
    if [ ! -x "$musl" ]; then
        rpt "pendiente (R21): no existe \`target/musl/aarch64-unknown-linux-musl/release/crewdeck\`. No cuenta como fallo."
        rpt
        return 0
    fi
    old="$REPO/dist/core/linux"
    if [ ! -f "$old/index.json" ]; then
        rpt "pendiente: no hay paquete vigente en \`dist/core/linux/\` sobre el que actualizar (\`scripts/build-mole.sh linux --package\`)."
        rpt
        return 0
    fi
    mkdir -p "$CAND/linux-out/6b"
    set +e
    docker run --platform linux/arm64 -v "$musl":/bin-crewdeck/crewdeck:ro -v "$old":/old:ro -v "$DISTD":/new:ro \
        -v "$UM":/um:ro -v "$CAND/linux-out/6b":/out -e HOSTUID="$(id -u)" -e HOSTGID="$(id -g)" --rm debian:bookworm \
        bash /um/core-update-6b.sh > "$CAND/logs/core-6b.log" 2>&1
    rc=$?
    set -e
    fence < "$CAND/logs/core-6b.log"
    if [ "$rc" -ne 0 ]; then raise 30 "6b: crewdeck core update o doctor fallan con el paquete candidato (salida $rc)"; fi
    rpt "6b correcto."
    rpt
}

step_tests_macos() {
    local v f ncalls
    rpt "### macOS: guarda de \`mo update\` (P-18) en Docker, sin red"
    rpt
    v="$CAND/linux-out/inert-macos"
    mkdir -p "$v"
    set +e
    docker run --platform linux/arm64 --network none -v "$UNP/aarch64/$(jq -r .root "$DISTD/mole-$PKG_VER-macos-aarch64.manifest.json")":/tree:ro \
        -v "$UM":/um:ro -v "$v":/out -e HOSTUID="$(id -u)" -e HOSTGID="$(id -g)" --rm debian:bookworm bash /um/inert-test.sh macos > "$CAND/logs/inert-macos.log" 2>&1
    set -e
    f="$v/result.env"
    if [ ! -f "$f" ]; then
        rpt "**No se obtuvo el resultado** (ver \`logs/inert-macos.log\`)."
        raise 30 "falló la prueba de la guarda de update en macOS"
    else
        # shellcheck disable=SC1090
        . "$f"
        rpt "- \`mole update\` con \`.crewdeck-manifest.json\`: salida $INERT_UPDATE_RC, $INERT_UPDATE_ATTEMPTS intentos de curl/wget/git/go/sudo."
        rpt "- \`mole update --nightly\` con marcador: salida $INERT_NIGHTLY_RC, $INERT_NIGHTLY_ATTEMPTS intentos."
        rpt "- Diferencias en todo \`\$HOME\` antes y después: $([ "$INERT_HOME_DIFF" = 0 ] && echo ninguna || echo '**HAY**')."
        rpt "- Transcripción (con un control sin marcador, informativo): \`linux-out/inert-macos/inert.txt\`."
        rpt
        if [ "$INERT_UPDATE_RC" = 0 ] || [ "$INERT_UPDATE_ATTEMPTS" != 0 ] || [ "$INERT_NIGHTLY_ATTEMPTS" != 0 ] || [ "$INERT_HOME_DIFF" != 0 ]; then
            raise 50 "la guarda de mo update (P-18) no deja inerte el árbol de macOS"
        fi
    fi
    rpt "### macOS: \`--dry-run\` con el \`sudo\` falso delante"
    rpt
    if [ "${MAC_SAMPLES:-}" = ok ]; then
        ncalls="$(grep -c . "$CAND/logs/macos-sudo.calls" 2> /dev/null || true)"
        rpt "- Sondeos de sudo que el falso bloqueó durante las muestras: ${ncalls:-0} (informativo: Mole sondea y sigue)."
        if grep -rIlE 'Password:|Authentication failed|a password is required|sudo: ' "$SAMPLES_CAND/macos" 2> /dev/null | grep -v 'command.txt' | head -3 | grep -q .; then
            rpt "- **Aparece un aviso o prompt de contraseña** en: $(grep -rIlE 'Password:|Authentication failed|a password is required|sudo: ' "$SAMPLES_CAND/macos" | head -3 | tr '\n' ' ')"
            raise 50 "una muestra de macOS muestra un prompt de contraseña (P-08)"
        else
            rpt "- Ninguna muestra muestra un prompt de contraseña."
        fi
        rpt "- Comparar con la auditoría de R1 (\`docs/recon/mole-macos.md\`): persona."
    else
        rpt "pendiente (sin muestras de macOS)."
    fi
    rpt
    rpt "### macOS: \`crewdeck\` sobre el \`mo\` candidato, en el Mac"
    rpt
    if [ "${MAC_SAMPLES:-}" != ok ]; then
        rpt "pendiente (sin muestras de macOS)."
    elif ! [ -x "$HOME/.cargo/bin/cargo" ] && ! command -v cargo > /dev/null 2>&1; then
        rpt "pendiente (A-01): no hay \`cargo\` en este Mac. No cuenta como fallo."
    else
        rpt "pendiente: hay \`cargo\` en este Mac, pero la aceptación de macOS se prueba en Docker (arriba); el mapeo de las muestras de macOS ya pasó con \`cargo test\`."
    fi
    rpt
}

step_report() {
    step 7 "Veredicto"
    rpt "- Versión anterior: \`$OLD_REF\` (\`${OLD_COMMIT:0:7}\`). Nueva: Mole $MOLE_VER (\`$NEWREF\`, \`${COMMIT:0:7}\`), paquete \`$PKG_VER\`."
    rpt "- Muestras candidatas: \`contracts/samples/candidates/$(basename "$SAMPLES_CAND")/\`."
    rpt "- Nada de \`vendor/\`, las muestras vigentes ni el código se ha tocado; no hay commit. \`RESULT\` guarda el código."
    rpt
}

cmd_cycle() { # <so> [args...]
    OS="$1"
    shift
    local ref="" i
    QUICK=0
    PATCHES=""
    BUILDREV=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --quick) QUICK=1 ;;
            --patches)
                [ $# -ge 2 ] || usage
                PATCHES="$(abspath "$2")"
                shift
                ;;
            --build-rev)
                [ $# -ge 2 ] || usage
                BUILDREV="$2"
                shift
                ;;
            -h | --help) usage ;;
            -*) die 2 "opción desconocida: $1" ;;
            *)
                [ -z "$ref" ] || die 2 "sobra un argumento: $1"
                ref="$1"
                ;;
        esac
        shift
    done
    os_vars "$OS"
    [ -n "$PATCHES" ] || PATCHES="$REPO/vendor/patches/$OS"
    [ -d "$PATCHES" ] || die 2 "no existe el directorio de parches: $PATCHES"
    case "$BUILDREV" in '' | [1-9] | [1-9][0-9]*) ;; *) die 2 "--build-rev debe ser un entero >= 1: $BUILDREV" ;; esac
    need_tools git docker jq curl
    need_lock
    docker info > /dev/null 2>&1 || die 2 "docker no está disponible"
    [ -x "$REPO/scripts/build-mole.sh" ] || die 2 "falta scripts/build-mole.sh (R8)"

    OLD_REF="$(lock_get "$OS" ref "$LOCKF")"
    OLD_COMMIT="$(lock_get "$OS" commit "$LOCKF")"
    # 1. resolver la versión
    resolve_ref "$OS" "$ref"
    C7="${COMMIT:0:7}"
    REFNAME="$USERREF"
    CAND="$UMROOT/$OS-$C7"
    SAMPLES_CAND="$SAMPLES_ROOT/candidates/$OS-$MOLE_VER+$C7"
    [ ! -e "$CAND" ] || die 2 "ya existe $CAND: bórralo a mano (o mueve el candidato anterior) y repite"
    [ ! -e "$SAMPLES_CAND" ] || die 2 "ya existe $SAMPLES_CAND: bórralo a mano y repite"
    mkdir -p "$CAND/logs" "$CAND/tmp"
    export TMPDIR="$CAND/tmp"
    BODY="$CAND/logs/report.body.md"
    : > "$BODY"
    trap finish EXIT
    if [ -z "$BUILDREV" ]; then
        if [ "$COMMIT" = "$OLD_COMMIT" ]; then BUILDREV=2; else BUILDREV=1; fi
    fi

    step 1 "Resolver la versión"
    rpt "| | Fijado en \`vendor/mole.lock\` | Candidato |"
    rpt "|---|---|---|"
    rpt "| ref | \`$OLD_REF\` | \`$USERREF\` → \`$NEWREF\` |"
    rpt "| commit | \`$OLD_COMMIT\` | \`$COMMIT\` |"
    rpt "| tag | \`$OLD_REF\` | $([ "$TAGGED" = true ] && echo "\`$TAG\`" || echo "ninguno (se empaqueta como \`$MOLE_VER-g$C7-cd$BUILDREV\`, H-31)") |"
    rpt "| rama | \`$BRANCH\` | \`$BRANCH\` (el commit pertenece a la rama) |"
    rpt
    if [ "$COMMIT" = "$OLD_COMMIT" ]; then
        rpt "El candidato es el mismo commit que el del lock: se sigue para probar el procedimiento (el paquete sale como \`cd$BUILDREV\`; \`--build-rev\` lo cambia)."
        rpt
        say "es el mismo commit que el del lock; se sigue para probar el procedimiento"
    fi
    awk -v sec="$OS" -v ref="$NEWREF" -v commit="$COMMIT" '
        /^[ \t]*\[/ { cur = $0; gsub(/[][ \t]/, "", cur) }
        cur == sec && /^[ \t]*ref[ \t]*=/ { print "ref = \"" ref "\""; next }
        cur == sec && /^[ \t]*commit[ \t]*=/ { print "commit = \"" commit "\""; next }
        { print }' "$LOCKF" > "$CAND/mole.lock.new"
    rpt "\`mole.lock.new\`: igual que el vigente salvo \`ref\` y \`commit\` de $OS."
    rpt
    {
        echo "OS=$OS"
        echo "USERREF=$USERREF"
        echo "REF=$NEWREF"
        echo "COMMIT=$COMMIT"
        echo "TAGGED=$TAGGED"
        echo "MOLE_VERSION=$MOLE_VER"
        echo "BUILD_REV=$BUILDREV"
    } > "$CAND/candidate.env"
    mkdir -p "$SAMPLES_ROOT/candidates"

    step_build
    echo "PKG_VERSION=$PKG_VER" >> "$CAND/candidate.env"
    if [ "$OS" = linux ]; then step_samples_linux; else step_samples_macos; fi
    step_diff
    step_watch
    step_tests
    step_report
}

# =====================================================================================================
# accept
# =====================================================================================================
env_get() { { grep "^$2=" "$1" || true; } | head -1 | cut -d= -f2-; }

cmd_accept() { # <so> <ref> [--allow-untagged] [--yes]
    local os="${1:-}" ref="${2:-}" allow=0 yes=0 d c hit found="" n=0 code typed pkg tagged commit newref stale f
    [ $# -ge 2 ] || usage
    shift 2
    while [ $# -gt 0 ]; do
        case "$1" in
            --allow-untagged) allow=1 ;;
            --yes) yes=1 ;;
            *) die 2 "opción desconocida: $1" ;;
        esac
        shift
    done
    os_vars "$os"
    [ -f "$LOCKF" ] || die 2 "no existe $LOCKF"
    for d in "$UMROOT/$os"-*/; do
        [ -f "${d}candidate.env" ] || continue
        c="${d}candidate.env"
        hit=0
        if [ "$(env_get "$c" USERREF)" = "$ref" ] || [ "$(env_get "$c" REF)" = "$ref" ]; then hit=1; fi
        if printf '%s\n' "$ref" | grep -Eq '^[0-9a-f]{7,40}$'; then
            case "$(env_get "$c" COMMIT)" in "$ref"*) hit=1 ;; esac
        fi
        if [ "$hit" = 1 ]; then
            found="${d%/}"
            n=$((n + 1))
        fi
    done
    [ "$n" -ge 1 ] || die 2 "no hay candidato de $os para '$ref' en target/update-mole/ (ejecuta antes scripts/update-mole.sh $os $ref)"
    [ "$n" -eq 1 ] || die 2 "hay $n candidatos de $os que coinciden con '$ref'; usa el commit completo"
    [ -f "$found/RESULT" ] || die 2 "el candidato $found no tiene RESULT: el ciclo no terminó"
    code="$(tr -d '[:space:]' < "$found/RESULT")"
    pkg="$(env_get "$found/candidate.env" PKG_VERSION)"
    tagged="$(env_get "$found/candidate.env" TAGGED)"
    commit="$(env_get "$found/candidate.env" COMMIT)"
    newref="$(env_get "$found/candidate.env" REF)"
    case "$code" in
        20 | 30 | 40 | 50) die 2 "no se acepta: el veredicto del candidato es $(verdict_name "$code") ($code). Corrige la causa y repite el ciclo (informe: $found/REPORT.md)" ;;
        0) ;;
        10)
            echo "El candidato tiene avisos (veredicto REVISAR, 10). Hay que revisarlos antes de aceptar:"
            sed -n '/^Motivos del veredicto/,/^## /p' "$found/REPORT.md" | sed '$d' | sed 's/^/  /'
            echo "(informe completo: $found/REPORT.md)"
            ;;
        *) die 2 "RESULT no válido en $found: '$code'" ;;
    esac
    [ -f "$found/mole.lock.new" ] && [ -d "$found/patches.new" ] || die 2 "al candidato le faltan mole.lock.new o patches.new"
    if [ "$tagged" != true ] && [ "$allow" != 1 ]; then
        die 2 "'$ref' (${commit:0:7}) no es un tag de release: P-01 fija releases. Si de verdad quieres fijar un commit sin tag, repite con --allow-untagged"
    fi
    echo "Se va a ACTUALIZAR $os: ${newref} (${commit:0:7}), paquete $pkg"
    echo "  vendor/mole.lock  <- $found/mole.lock.new"
    echo "  vendor/patches/$os/ <- $found/patches.new/ ($(ls "$found/patches.new" | grep -c .) parches)"
    echo "No toca muestras, código ni Git."
    if [ "$yes" != 1 ]; then
        [ -t 0 ] || die 2 "accept pide confirmación y no hay terminal; --yes solo vale en una copia de pruebas"
        printf 'Para confirmar escribe la versión del paquete (%s): ' "$pkg"
        read -r typed
        [ "$typed" = "$pkg" ] || die 2 "no coincide: no se ha cambiado nada"
    fi
    cp "$found/mole.lock.new" "$LOCKF"
    mkdir -p "$REPO/vendor/patches/$os"
    stale="$(cd "$REPO/vendor/patches/$os" && ls | grep -E '^[0-9]{4}-.*\.patch$' || true)"
    for f in $stale; do [ -f "$found/patches.new/$f" ] || rm -f "$REPO/vendor/patches/$os/$f"; done
    cp "$found/patches.new/"*.patch "$REPO/vendor/patches/$os/"
    echo
    echo "Aceptado. Siguientes pasos (a mano o en una tarjeta de programador-p):"
    echo "  1. Promover las muestras: contracts/samples/candidates/$os-* -> contracts/samples/$os/ (o conservar las dos mientras se ajusta el mapeo)."
    echo "  2. Si hubo AVISO de esquema o código 40: ajustar core/src/backend/mole_map/ y sus tests."
    echo "  3. Si cambia el contrato publicado: subir schema_version y actualizar contracts/v1.md (lo decide el usuario)."
    echo "  4. scripts/build-mole.sh $os --package --build-rev $(env_get "$found/candidate.env" BUILD_REV) --out dist/, tests y commit semántico (A-04)."
    echo "  5. Firmar y publicar (D-17, A-05, A-06, A-09) o copiar dist/ y ejecutar crewdeck core update --from en cada máquina."
}

# =====================================================================================================
# patches: la serie de parches del cliente (patches/macos/) contra una release oficial de Mole
# =====================================================================================================
# `crewdeck core update` (macOS) baja la release oficial de tw93/Mole y aplica en el cliente la serie
# de patches/macos/ (series.json fija el orden, el fuzz maximo y los tags probados). Si un parche no
# aplica contra una version nueva, el cliente no instala nada y apunta aqui: este comando reproduce
# el conflicto en una carpeta nueva y deja el clon listo para regenerar el parche.
cmd_patches() { # [<tag>]
    local ref="${1:-}" series="$REPO/patches/macos/series.json" fuzz tag clone out status name offsets rc=0
    need_tools git jq patch
    need_lock
    [ -f "$series" ] || die 2 "no existe $series"
    fuzz="$(jq -r '.max_fuzz' "$series")"
    if [ -z "$ref" ]; then
        REFS="$(git ls-remote "$UPSTREAM" 'refs/tags/V*')" || die 2 "no se pudo leer $UPSTREAM"
        os_vars macos
        ref="$(tags_of "$TAG_RE" | tail -1 | awk '{ print $1 }')"
        [ -n "$ref" ] || die 2 "no hay tags V<x>.<y>.<z> en $UPSTREAM"
    fi
    tag="$ref"
    clone="$UMROOT/patches-$tag"
    [ ! -e "$clone" ] || die 2 "$clone ya existe: borralo a mano para repetir"
    mkdir -p "$UMROOT"
    say "clonando $UPSTREAM @ $tag (superficial) en $clone"
    git clone -q --depth 1 --branch "$tag" "$UPSTREAM" "$clone" 2> /dev/null || die 2 "no se pudo clonar $tag"
    echo "tag $tag, commit $(git -C "$clone" rev-parse HEAD)"
    echo "serie: patches/macos (nivel $(jq -r '.level' "$series"), fuzz maximo $fuzz; probada con: $(jq -r '[.tested[].tag] | join(", ")' "$series"))"
    for name in $(jq -r '.patches[].name' "$series"); do
        out="$(patch -p1 -N -f -F"$fuzz" --no-backup-if-mismatch -d "$clone" -i "$REPO/patches/macos/$name" < /dev/null 2>&1)" && status=0 || status=$?
        if [ "$status" -ne 0 ]; then
            echo "  $name: NO APLICA"
            printf '%s\n' "$out" | sed 's/^/      /'
            rc=20
            break
        fi
        offsets="$(printf '%s\n' "$out" | grep -c 'offset\|fuzz' || true)"
        if [ "$offsets" -gt 0 ]; then
            echo "  $name: aplica con desplazamiento o fuzz ($offsets avisos): conviene regenerarlo"
        else
            echo "  $name: aplica limpio"
        fi
        git -C "$clone" add -A
        git -C "$clone" -c user.name=crewdeck -c user.email=crewdeck@localhost commit -q -m "$name" > /dev/null
    done
    if [ "$rc" -eq 0 ]; then
        echo "toda la serie aplica sobre $tag. Si no es un tag de 'tested', anota tag y commit en patches/macos/series.json."
        return 0
    fi
    cat << EOF

La instalacion vigente no se toca; los clientes siguen con la version parcheada anterior.
Para regenerar $name:
  1. cd $clone   (los parches anteriores ya estan aplicados y confirmados; los rechazos estan en *.rej)
  2. Resuelve a mano los hunks rechazados y borra los *.rej.
  3. git diff HEAD > $REPO/patches/macos/$name
  4. Repite con los parches siguientes de la serie (git commit tras cada uno).
  5. Sube "level" en patches/macos/series.json, anade {tag, commit} a "tested" y copia la serie a
     vendor/patches/macos/ (un test comprueba que son identicas).
  6. cargo test -p crewdeck-core --test pkg_upstream y, con la serie nueva, la prueba real:
     HOME=\$(mktemp -d) crewdeck core update   (nunca sobre tu ~/.local/share).
EOF
    return 20
}

# =====================================================================================================
[ $# -ge 1 ] || usage
sub="$1"
shift
case "$sub" in
    check) [ $# -eq 0 ] || usage; cmd_check ;;
    linux | macos) cmd_cycle "$sub" "$@" ;;
    accept) cmd_accept "$@" ;;
    patches) [ $# -le 1 ] || usage; cmd_patches "$@" ;;
    -h | --help) usage ;;
    *) usage ;;
esac
