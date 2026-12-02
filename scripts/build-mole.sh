#!/usr/bin/env bash
# build-mole.sh: compila el Mole parcheado de Crewdeck y lo empaqueta por SO y
# arquitectura (plan v4, P-02, P-15, secciones 12.2 a 12.4 y 12.7;
# contracts/core-package.md manda sobre el plan).
#
#   scripts/build-mole.sh <macos|linux> [--lock <fichero>] [--patches <dir>]
#       [--out <dir>] [--package] [--sign <clave>] [--build-rev <N>]
#       [--src <repo-git>] [--allow-untagged] [--keep]
#
# Corre en el Mac (o en cualquier host con bash, git, docker, jq y shasum). Nunca
# compila en la maquina de destino: los binarios Go salen de un contenedor con la
# imagen que pide el go.mod del commit fijado.
#
# Salida:
#   0   bien
#   2   uso, lock o ref invalidos, falta docker/git/jq, commit inexistente
#   20  un parche no aplica: «patch failed: <fichero>» y la ruta del clon
#   30  falla la compilacion, el empaquetado, la firma o los checksums
#
# Sin --package: compila y deja los arboles sin empaquetar en
# <out>/tree/<so>/<nombre>/. Con --package: deja <out>/core/<so>/ (12.2):
#   mole-<ver>-<so>-<arch>.tar.gz + .manifest.json (una por arquitectura),
#   mole-<ver>-src.tar.gz, index.json, SHA256SUMS [+ SHA256SUMS.minisig].
# Linux: aarch64 y x86_64. macOS: aarch64.
#
# Sin recorte (D-12 sin marcas): se empaqueta todo lo que empaqueta Mole.
# GANCHO DE RECORTE (vacio): si el usuario marca filas de la seccion 7, aqui se
# aplicarian sus parches de nivel 1 (basta con otro NNNN-*.patch en
# vendor/patches/<so>/) y, para el nivel 0, una lista de ficheros a excluir en
# la funcion normalize_tree (variable TRIM_EXCLUDE, hoy vacia). No hay listas
# negras.
#
# Dependencias del host: bash >= 3.2, git, docker, jq, shasum (o sha256sum).

set -euo pipefail

SELF="${BASH_SOURCE[0]}"
SELF_DIR="$(cd "$(dirname "$SELF")" && pwd -P)"

# --------------------------------------------------------------------------
# Parte interior: se ejecuta DENTRO del contenedor Go (build-mole.sh __inner).
# --------------------------------------------------------------------------

# Ficheros que el recorte de nivel 0 sacaria del arbol (D-12: ninguno).
TRIM_EXCLUDE=""

normalize_tree() { # <dir-raiz-del-arbol> [strict]  (strict: sin enlaces; solo para paquetes)
    local root="$1" bad=""
    [ "${2:-}" != strict ] || bad="$(find "$root" ! -type f ! -type d | head -5)"
    if [ -n "$bad" ]; then
        echo "el arbol contiene enlaces o ficheros especiales:" >&2
        echo "$bad" >&2
        return 1
    fi
    if [ -n "$TRIM_EXCLUDE" ]; then
        local f
        for f in $TRIM_EXCLUDE; do rm -rf -- "${root:?}/$f"; done
    fi
    find "$root" -type d -exec chmod 755 {} +
    find "$root" -type f -perm -u+x -exec chmod 755 {} +
    find "$root" -type f ! -perm -u+x -exec chmod 644 {} +
}

pack_tree() { # <dir-padre> <nombre> <salida.tar.gz>
    tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$B_SDE" \
        -C "$1" -cf - "$2" | gzip -n -9 > "$3"
}

files_tsv() { # <dir-raiz> -> ruta<TAB>sha256<TAB>modo, orden C
    local root="$1" f
    (cd "$root" && find . -type f -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' f; do
        f="${f#./}"
        printf '%s\t%s\t%s\n' "$f" "$(sha256sum -- "$f" | cut -d' ' -f1)" "$(stat -c '%a' -- "$f")"
    done)
}

write_notice() { # <dir-raiz>
    local patches="$B_PATCH_LIST"
    [ -n "$patches" ] || patches="ninguno"
    cat > "$1/CREWDECK-NOTICE.md" << EOF
# Crewdeck: aviso sobre este árbol

Este árbol contiene Mole (https://github.com/tw93/Mole, GPL-3.0), commit \`$B_COMMIT\`, modificado por Crewdeck el $B_PATCH_DATE con los parches \`$patches\`. Fuente correspondiente: \`mole-$B_VER-src.tar.gz\` en la misma release o carpeta. Crewdeck no es un producto del proyecto Mole ni está respaldado por él.
EOF
}

write_rebuild_sh() { # <fichero>: ordenes que corren DENTRO del contenedor, con el arbol en /w
    {
        echo '#!/bin/bash'
        echo 'set -e'
        echo 'cd /w'
        echo 'for p in /patches/*.patch; do git apply --whitespace=nowarn "$p"; done'
        echo "export GOFLAGS='-mod=vendor -buildvcs=false'"
        if [ "$B_OS" = linux ]; then
            echo "scripts/build-release.sh $B_MOLE_VER > /dev/null"
            echo 'for a in aarch64 x86_64; do'
            echo "    d=/tmp/rb-\$a; mkdir -p \$d; tar -xzf release/mole-$B_MOLE_VER-linux-\$a.tar.gz -C \$d"
            echo "    (cd \$d/mole-$B_MOLE_VER-linux-\$a && sha256sum bin/*-go | sed \"s|  bin/|  \$a:bin/|\")"
            echo 'done'
        else
            echo 'for t in analyze status; do'
            echo "    GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags '-s -w' -o bin/\$t-go ./cmd/\$t"
            echo 'done'
            echo 'sha256sum bin/analyze-go bin/status-go | sed "s|  bin/|  aarch64:bin/|"'
        fi
    } > "$1"
    chmod 755 "$1"
}

write_build_md() { # <fichero>
    local hashes
    hashes="$(awk -F'\t' '$1 ~ /-go$/ { n = FILENAME; sub(/\.files\.tsv$/, "", n); sub(/.*-/, "", n); print $2 "  " n ":" $1 }' /work/out/*.files.tsv | LC_ALL=C sort -k2)"
    cat > "$1" << EOF
# Cómo reconstruir mole-$B_VER ($B_OS)

Fuente correspondiente (GPL-3.0 §6) del paquete \`mole-$B_VER-$B_OS-*\`.
Mole: https://github.com/tw93/Mole, commit \`$B_COMMIT\` (ref \`$B_REF\`).
Crewdeck no es un producto del proyecto Mole ni está respaldado por él.

Contenido de este archivo:

- \`mole/\`: el commit de Mole sin tocar (\`git archive\`).
- \`patches/\`: la serie de parches de Crewdeck, en orden: ${B_PATCH_LIST:-ninguno}.
- \`vendor/\`: dependencias Go (\`go mod vendor\` sobre el árbol parcheado), para compilar sin red.
- \`mole.lock\`: los commits fijados.
- \`build-mole.sh\`: el script que produjo el paquete (\`scripts/build-mole.sh\` del repo de Crewdeck).
- \`rebuild.sh\`: las órdenes de compilación que corren dentro del contenedor.

Imagen y toolchain: \`$B_IMAGE\` (\`$B_GOVERSION\`).

## Órdenes exactas (sin red)

\`\`\`sh
tar xzf mole-$B_VER-src.tar.gz && cd mole-$B_VER-src
cp -R mole work && cp -R vendor work/vendor
docker run --rm --network none -v "\$PWD/work":/w -v "\$PWD/patches":/patches:ro \\
  -v "\$PWD/rebuild.sh":/rebuild.sh:ro -e GOTOOLCHAIN=local -e GOCACHE=/tmp/gocache -e HOME=/tmp \\
  -e CGO_ENABLED=0 $B_IMAGE bash /rebuild.sh
\`\`\`

Los binarios Go resultantes son idénticos bit a bit a los del paquete (sha256):

\`\`\`
$hashes
\`\`\`

El árbol del paquete es lo que empaqueta Mole para ese SO (macOS: \`mole\`, \`mo\`, \`bin/\`, \`lib/\` y los dos
binarios Go) más \`LICENSE\` y \`CREWDECK-NOTICE.md\`. No se recorta nada (D-12 sin marcas).
EOF
}

inner() {
    export HOME=/tmp GOCACHE=/tmp/gocache CGO_ENABLED=0
    git config --global --add safe.directory '*'
    mkdir -p /work/out /work/stage
    trap 'chown -R "$B_UID:$B_GID" /work 2> /dev/null || true' EXIT
    cd /work/mole-src
    go version | awk '{print $3}' > /work/out/go.version
    B_GOVERSION="$(cat /work/out/go.version)"

    # Dependencias vendorizadas: la misma fuente sirve para el paquete y para
    # la fuente correspondiente (12.7).
    go mod vendor
    export GOFLAGS="-mod=vendor -buildvcs=false"

    local arch goarch name stage
    if [ "$B_OS" = linux ]; then
        local mv="$B_MOLE_VER"
        [ "$(tr -d '[:space:]' < VERSION)" = "$mv" ] || {
            echo "VERSION del commit ($(tr -d '[:space:]' < VERSION)) no coincide con $mv" >&2
            return 1
        }
        scripts/build-release.sh "$mv" > /work/out/build-release.log 2>&1 || {
            cat /work/out/build-release.log >&2
            return 1
        }
        for arch in aarch64 x86_64; do
            name="mole-$B_VER-linux-$arch"
            tar -xzf "release/mole-$mv-linux-$arch.tar.gz" -C /work/stage
            mv "/work/stage/mole-$mv-linux-$arch" "/work/stage/$name"
        done
    else
        # shellcheck disable=SC2043  # una sola arquitectura en macOS; la lista crece si alguien pide x86_64
        for pair in aarch64:arm64; do
            arch="${pair%%:*}"
            goarch="${pair#*:}"
            name="mole-$B_VER-macos-$arch"
            stage="/work/stage/$name"
            mkdir -p "$stage"
            git archive --format=tar HEAD -- mole mo bin lib LICENSE | tar -x -C "$stage"
            local tool
            for tool in analyze status; do
                GOOS=darwin GOARCH="$goarch" go build -trimpath -ldflags "-s -w" \
                    -o "$stage/bin/$tool-go" "./cmd/$tool"
            done
        done
    fi

    for stage in /work/stage/mole-"$B_VER"-"$B_OS"-*; do
        name="$(basename "$stage")"
        arch="${name##*-}"
        write_notice "$stage"
        normalize_tree "$stage" strict
        files_tsv "$stage" > "/work/out/$name.files.tsv"
        if [ "$B_PACKAGE" = 1 ]; then
            pack_tree /work/stage "$name" "/work/out/$name.tar.gz"
        fi
    done

    if [ "$B_PACKAGE" = 1 ]; then
        local s="/work/src/mole-$B_VER-src" p
        mkdir -p "$s/mole" "$s/patches"
        git archive --format=tar "$B_COMMIT" | tar -x -C "$s/mole"
        for p in $B_PATCHES_SPACED; do cp "/patches/$p" "$s/patches/$p"; done
        cp /lockfile "$s/mole.lock"
        cp -R /work/mole-src/vendor "$s/vendor"
        cp /build-mole.sh "$s/build-mole.sh"
        write_build_md "$s/BUILD.md"
        write_rebuild_sh "$s/rebuild.sh"
        normalize_tree "$s"
        pack_tree /work/src "mole-$B_VER-src" "/work/out/mole-$B_VER-src.tar.gz"
    fi

    if [ "$B_PACKAGE" != 1 ]; then
        mkdir -p /work/out/tree
        mv /work/stage/mole-* /work/out/tree/
    fi
}

if [ "${1:-}" = "__inner" ]; then
    shift
    inner "$@"
    exit $?
fi

# --------------------------------------------------------------------------
# Parte del host.
# --------------------------------------------------------------------------

REPO="$(cd "$SELF_DIR/.." && pwd -P)"
EXIT_USAGE=2
EXIT_PATCH=20
EXIT_BUILD=30

die() { # <codigo> <mensaje...>
    local code="$1"
    shift
    echo "build-mole: $*" >&2
    exit "$code"
}

usage() {
    sed -n '2,/^$/p' "$SELF" | sed 's/^# \{0,1\}//' | head -40 >&2
    exit "$EXIT_USAGE"
}

sha256_file() { # <fichero> -> hash
    if command -v shasum > /dev/null 2>&1; then
        shasum -a 256 -- "$1" | cut -d' ' -f1
    else
        sha256sum -- "$1" | cut -d' ' -f1
    fi
}

abspath() { # <ruta> -> ruta absoluta sin exigir que exista el ultimo componente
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

# ---- argumentos ----
[ $# -ge 1 ] || usage
OS="$1"
shift
case "$OS" in
    macos | linux) ;;
    -h | --help) usage ;;
    *) die $EXIT_USAGE "SO desconocido: $OS (macos|linux)" ;;
esac

LOCK="$REPO/vendor/mole.lock"
PATCHES="$REPO/vendor/patches/$OS"
OUT="$REPO/dist"
PACKAGE=0
SIGN_KEY=""
BUILD_REV=1
SRC_REPO="${MOLE_SRC:-}"
KEEP="${BUILD_MOLE_KEEP:-0}"

while [ $# -gt 0 ]; do
    case "$1" in
        --lock) [ $# -ge 2 ] || usage; LOCK="$(abspath "$2")"; shift 2 ;;
        --patches) [ $# -ge 2 ] || usage; PATCHES="$(abspath "$2")"; shift 2 ;;
        --out) [ $# -ge 2 ] || usage; OUT="$(abspath "$2")"; shift 2 ;;
        --package) PACKAGE=1; shift ;;
        --sign) [ $# -ge 2 ] || usage; SIGN_KEY="$(abspath "$2")"; shift 2 ;;
        --build-rev) [ $# -ge 2 ] || usage; BUILD_REV="$2"; shift 2 ;;
        --src) [ $# -ge 2 ] || usage; SRC_REPO="$(abspath "$2")"; shift 2 ;;
        --allow-untagged) shift ;; # aceptado: un commit sin tag se empaqueta como <ver>-g<commit7>-cd<N>
        --keep) KEEP=1; shift ;;
        -h | --help) usage ;;
        *) die $EXIT_USAGE "opcion desconocida: $1" ;;
    esac
done

case "$BUILD_REV" in
    '' | *[!0-9]* | 0) die $EXIT_USAGE "--build-rev debe ser un entero >= 1: $BUILD_REV" ;;
esac
[ -z "$SIGN_KEY" ] || [ "$PACKAGE" = 1 ] || die $EXIT_USAGE "--sign exige --package"
[ -z "$SIGN_KEY" ] || [ -f "$SIGN_KEY" ] || die $EXIT_USAGE "no existe la clave: $SIGN_KEY"
[ -f "$LOCK" ] || die $EXIT_USAGE "no existe el lock: $LOCK"
[ -d "$PATCHES" ] || die $EXIT_USAGE "no existe el directorio de parches: $PATCHES"

for tool in git docker jq; do
    command -v "$tool" > /dev/null 2>&1 || die $EXIT_USAGE "falta $tool en el host"
done
command -v shasum > /dev/null 2>&1 || command -v sha256sum > /dev/null 2>&1 \
    || die $EXIT_USAGE "falta shasum o sha256sum en el host"
docker info > /dev/null 2>&1 || die $EXIT_USAGE "docker no esta disponible"

# ---- lock ----
UPSTREAM="$(lock_get "" upstream "$LOCK")"
REF="$(lock_get "$OS" ref "$LOCK")"
COMMIT="$(lock_get "$OS" commit "$LOCK")"
[ -n "$UPSTREAM" ] || die $EXIT_USAGE "$LOCK: falta upstream"
[ -n "$REF" ] || die $EXIT_USAGE "$LOCK: falta [$OS] ref"
case "$COMMIT" in
    *[!0-9a-f]* | '') die $EXIT_USAGE "$LOCK: [$OS] commit invalido: '$COMMIT'" ;;
esac
[ "${#COMMIT}" = 40 ] || die $EXIT_USAGE "$LOCK: [$OS] commit debe tener 40 caracteres hex"
C7="${COMMIT:0:7}"

# ---- parches (cualquier NNNN-*.patch, en orden) ----
PATCH_LIST=""
for f in $(cd "$PATCHES" && ls | LC_ALL=C sort); do
    case "$f" in
        [0-9][0-9][0-9][0-9]-*.patch) PATCH_LIST="$PATCH_LIST $f" ;;
        *) echo "build-mole: aviso: se ignora $f (no es NNNN-*.patch)" >&2 ;;
    esac
done
PATCH_LIST="${PATCH_LIST# }"
[ -n "$PATCH_LIST" ] || echo "build-mole: aviso: $PATCHES no tiene parches; se compila Mole sin tocar" >&2
PATCH_LIST_COMMA="$(printf '%s' "$PATCH_LIST" | sed 's/ /, /g')"

# ---- area de trabajo ----
WORK_ROOT="${BUILD_MOLE_WORK:-$REPO/target/build-mole}"
mkdir -p "$WORK_ROOT"
WORK="$(mktemp -d "$WORK_ROOT/$OS.XXXXXX")"
LOG="$WORK/build.log"
DONE=0
cleanup() {
    if [ "$DONE" = 1 ] && [ "$KEEP" != 1 ]; then
        rm -rf "$WORK"
    else
        echo "build-mole: area de trabajo conservada: $WORK" >&2
    fi
}
trap cleanup EXIT

# ---- fuente: clon local con el commit, o clon de upstream en un contenedor ----
GIT_IMAGE="${BUILD_MOLE_GIT_IMAGE:-golang:1.26.10-bookworm}"
if [ -z "$SRC_REPO" ]; then
    if [ "$OS" = linux ]; then SRC_REPO="$HOME/Developer/Mole-linux"; else SRC_REPO="$HOME/Developer/Mole"; fi
fi
CLONE="$WORK/mole-src"
if [ -d "$SRC_REPO/.git" ] && git -C "$SRC_REPO" cat-file -e "$COMMIT^{commit}" 2> /dev/null; then
    git clone --quiet --no-checkout "$SRC_REPO" "$CLONE" 2>> "$LOG" || die $EXIT_BUILD "no se pudo clonar $SRC_REPO"
else
    echo "build-mole: $COMMIT no esta en $SRC_REPO; clonando $UPSTREAM en un contenedor" >&2
    docker run --rm -v "$WORK":/w -w /w -e HOME=/tmp --user "$(id -u):$(id -g)" "$GIT_IMAGE" \
        git clone --quiet "$UPSTREAM" mole-src >> "$LOG" 2>&1 \
        || die $EXIT_BUILD "no se pudo clonar $UPSTREAM (ver $LOG)"
fi
git -C "$CLONE" cat-file -e "$COMMIT^{commit}" 2> /dev/null \
    || die $EXIT_USAGE "el commit $COMMIT no existe en $UPSTREAM ni en $SRC_REPO"
git -C "$CLONE" -c advice.detachedHead=false checkout --quiet --detach "$COMMIT" \
    || die $EXIT_BUILD "git checkout $COMMIT fallo"
[ "$(git -C "$CLONE" rev-parse HEAD)" = "$COMMIT" ] || die $EXIT_USAGE "HEAD no coincide con $COMMIT"

SDE="$(git -C "$CLONE" log -1 --format=%ct "$COMMIT")"

# ---- version de Mole y si el ref es un tag que apunta al commit ----
TAGGED=false
case "$OS:$REF" in
    macos:V[0-9]*.[0-9]*.[0-9]* | linux:V[0-9]*.[0-9]*.[0-9]*-linux)
        TAG_COMMIT="$(git -C "$CLONE" rev-parse -q --verify "refs/tags/$REF^{commit}" 2> /dev/null || true)"
        if [ -z "$TAG_COMMIT" ]; then
            echo "build-mole: aviso: el tag $REF no existe en el clon; se trata como commit sin tag" >&2
        elif [ "$TAG_COMMIT" != "$COMMIT" ]; then
            die $EXIT_USAGE "el tag $REF apunta a $TAG_COMMIT, no a $COMMIT del lock"
        else
            TAGGED=true
        fi
        ;;
esac
if [ "$TAGGED" = true ]; then
    MOLE_VER="${REF#V}"
    MOLE_VER="${MOLE_VER%-linux}"
else
    if [ "$OS" = linux ]; then
        MOLE_VER="$(git -C "$CLONE" show "$COMMIT:VERSION" 2> /dev/null | tr -d '[:space:]')"
    else
        MOLE_VER="$(git -C "$CLONE" show "$COMMIT:mole" 2> /dev/null | sed -n 's/^VERSION="\([0-9][0-9.]*\)".*/\1/p' | head -1)"
    fi
fi
case "$MOLE_VER" in
    [0-9]*.[0-9]*.[0-9]*) ;;
    *) die $EXIT_USAGE "no se pudo determinar la version de Mole (ref $REF, commit $C7): '$MOLE_VER'" ;;
esac
if [ "$TAGGED" = true ]; then
    PKG_VER="$MOLE_VER-cd$BUILD_REV"
else
    PKG_VER="$MOLE_VER-g$C7-cd$BUILD_REV"
fi

# ---- imagen Go derivada del go.mod del commit ----
GOMOD="$(git -C "$CLONE" show "$COMMIT:go.mod")" || die $EXIT_USAGE "el commit no tiene go.mod"
GOWANT="$(printf '%s\n' "$GOMOD" | sed -n 's/^toolchain go\([0-9][0-9.]*\).*/\1/p' | head -1)"
[ -n "$GOWANT" ] || GOWANT="$(printf '%s\n' "$GOMOD" | sed -n 's/^go \([0-9][0-9.]*\).*/\1/p' | head -1)"
[ -n "$GOWANT" ] || die $EXIT_USAGE "go.mod sin lineas go/toolchain"
GOTOOLCHAIN_VALUE=local
IMAGE="golang:$GOWANT-bookworm"
if ! docker image inspect "$IMAGE" > /dev/null 2>&1 && ! docker pull --quiet "$IMAGE" >> "$LOG" 2>&1; then
    GOMINOR="$(printf '%s' "$GOWANT" | cut -d. -f1-2)"
    IMAGE="golang:$GOMINOR-bookworm"
    GOTOOLCHAIN_VALUE="go$GOWANT"
    echo "build-mole: no existe golang:$GOWANT-bookworm; uso $IMAGE con GOTOOLCHAIN=$GOTOOLCHAIN_VALUE" >&2
    docker image inspect "$IMAGE" > /dev/null 2>&1 || docker pull --quiet "$IMAGE" >> "$LOG" 2>&1 \
        || die $EXIT_BUILD "no se pudo obtener la imagen $IMAGE"
fi
IMAGE_DIGEST="$(docker image inspect --format '{{index .RepoDigests 0}}' "$IMAGE" 2> /dev/null || true)"
case "$IMAGE_DIGEST" in
    *@sha256:*) IMAGE_REF="$IMAGE@${IMAGE_DIGEST#*@}" ;;
    *) IMAGE_REF="$IMAGE" ;;
esac

# ---- aplicar parches con git am --3way ----
export GIT_COMMITTER_NAME="Crewdeck build"
export GIT_COMMITTER_EMAIL="crewdeck@localhost"
export GIT_COMMITTER_DATE="$SDE +0000"
git -C "$CLONE" config user.name "$GIT_COMMITTER_NAME"
git -C "$CLONE" config user.email "$GIT_COMMITTER_EMAIL"
for p in $PATCH_LIST; do
    if ! git -C "$CLONE" -c core.hooksPath=/dev/null -c commit.gpgsign=false \
        am --3way --quiet "$PATCHES/$p" > "$WORK/am.log" 2>&1; then
        cat "$WORK/am.log" >&2
        echo "patch failed: $p" >&2
        echo "clon con el git am a medias: $CLONE" >&2
        trap - EXIT
        exit $EXIT_PATCH
    fi
done

# Fecha de la modificacion: la del ultimo parche (determinista).
if [ -n "$PATCH_LIST" ]; then
    PATCH_DATE="$(git -C "$CLONE" log --format=%as "$COMMIT..HEAD" | LC_ALL=C sort | tail -1)"
else
    PATCH_DATE="$(git -C "$CLONE" log -1 --format=%cs "$COMMIT")"
fi

# ---- compilar y empaquetar dentro del contenedor ----
echo "build-mole: $OS $PKG_VER (Mole $MOLE_VER, $C7, imagen $IMAGE, ${PATCH_LIST:-sin parches})" >&2
mkdir -p "$WORK/out"
INNER_ENV=(
    -e "B_OS=$OS" -e "B_VER=$PKG_VER" -e "B_MOLE_VER=$MOLE_VER" -e "B_COMMIT=$COMMIT"
    -e "B_REF=$REF" -e "B_SDE=$SDE" -e "B_PACKAGE=$PACKAGE" -e "B_PATCH_DATE=$PATCH_DATE"
    -e "B_PATCH_LIST=$PATCH_LIST_COMMA" -e "B_PATCHES_SPACED=$PATCH_LIST"
    -e "B_IMAGE=$IMAGE_REF" -e "B_UID=$(id -u)" -e "B_GID=$(id -g)"
    -e "GOTOOLCHAIN=$GOTOOLCHAIN_VALUE" -e "GOMODCACHE=/gomod"
)
if ! docker run --rm "${INNER_ENV[@]}" \
    -v "$WORK":/work -v "$PATCHES":/patches:ro -v "$LOCK":/lockfile:ro \
    -v "$SELF_DIR/build-mole.sh":/build-mole.sh:ro -v crewdeck-gomod:/gomod \
    -w /work "$IMAGE" bash /build-mole.sh __inner > "$WORK/inner.log" 2>&1; then
    tail -40 "$WORK/inner.log" >&2
    die $EXIT_BUILD "fallo la compilacion o el empaquetado (ver $WORK/inner.log)"
fi
GO_USED="$(cat "$WORK/out/go.version")"

# ---- sin --package: arboles sin empaquetar ----
if [ "$PACKAGE" != 1 ]; then
    DEST="$OUT/tree/$OS"
    rm -rf "$DEST"
    mkdir -p "$DEST"
    mv "$WORK"/out/tree/* "$DEST/"
    echo "build-mole: arboles en $DEST" >&2
    DONE=1
    exit 0
fi

# ---- manifest.json por arquitectura ----
SCHEMA_MIN="$(sed -n 's/^pub const SCHEMA_VERSION: u32 = \([0-9][0-9]*\);.*/\1/p' "$REPO/core/src/contract.rs" | head -1)"
[ -n "$SCHEMA_MIN" ] || die $EXIT_BUILD "no se encontro SCHEMA_VERSION en core/src/contract.rs"
MIN_CREWDECK="$(awk '/^\[/ { in_ws = ($0 == "[workspace.package]") } in_ws && /^version[ \t]*=/ { gsub(/.*=[ \t]*"|".*/, ""); print; exit }' "$REPO/Cargo.toml")"
[ -n "$MIN_CREWDECK" ] || die $EXIT_BUILD "no se encontro la version del workspace en Cargo.toml"

# crewdeck_commit: HEAD solo si scripts/ y vendor/ estan limpios (nada sin commitear
# que el commit no describa); si no, null.
CREWDECK_COMMIT=null
if [ -z "$(git -C "$REPO" status --porcelain --untracked-files=all -- scripts vendor 2> /dev/null)" ]; then
    HEADC="$(git -C "$REPO" rev-parse -q --verify HEAD 2> /dev/null || true)"
    [ -z "$HEADC" ] || CREWDECK_COMMIT="\"$HEADC\""
fi
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

PATCHES_TSV="$WORK/patches.tsv"
: > "$PATCHES_TSV"
for p in $PATCH_LIST; do
    printf '%s\t%s\n' "$p" "$(sha256_file "$PATCHES/$p")" >> "$PATCHES_TSV"
done

DEST_TMP="$WORK/dest"
mkdir -p "$DEST_TMP"
SRC_NAME="mole-$PKG_VER-src.tar.gz"
cp "$WORK/out/$SRC_NAME" "$DEST_TMP/$SRC_NAME"
SRC_SHA="$(sha256_file "$DEST_TMP/$SRC_NAME")"

ARCHES=""
for arch in aarch64 x86_64; do
    name="mole-$PKG_VER-$OS-$arch"
    [ -f "$WORK/out/$name.tar.gz" ] || continue
    ARCHES="$ARCHES $arch"
    cp "$WORK/out/$name.tar.gz" "$DEST_TMP/$name.tar.gz"
    jq -n \
        --arg version "$PKG_VER" --arg os "$OS" --arg arch "$arch" \
        --arg upstream "$UPSTREAM" --arg mole_version "$MOLE_VER" --arg ref "$REF" \
        --arg commit "$COMMIT" --argjson tagged "$TAGGED" --argjson build_rev "$BUILD_REV" \
        --argjson schema_min "$SCHEMA_MIN" --arg min_crewdeck "$MIN_CREWDECK" \
        --arg archive_name "$name.tar.gz" --arg archive_sha "$(sha256_file "$DEST_TMP/$name.tar.gz")" \
        --argjson archive_size "$(wc -c < "$DEST_TMP/$name.tar.gz" | tr -d ' ')" \
        --arg root "$name" --arg src_name "$SRC_NAME" --arg src_sha "$SRC_SHA" \
        --arg go "$GO_USED" --arg image "$IMAGE_REF" --argjson crewdeck_commit "$CREWDECK_COMMIT" \
        --arg built_at "$BUILT_AT" \
        --rawfile patches_tsv "$PATCHES_TSV" --rawfile files_tsv "$WORK/out/$name.files.tsv" '
        def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
        {
          format: 1,
          name: "mole",
          version: $version,
          os: $os,
          arch: $arch,
          mole: { upstream: $upstream, version: $mole_version, ref: $ref, commit: $commit, tagged: $tagged },
          build_rev: $build_rev,
          patches: (rows($patches_tsv) | map({ name: .[0], sha256: .[1] })),
          schema_compat: { min: $schema_min, max: null },
          min_crewdeck: $min_crewdeck,
          archive: { name: $archive_name, sha256: $archive_sha, size: $archive_size },
          root: $root,
          entrypoint: "mo",
          files: (rows($files_tsv) | map({ path: .[0], sha256: .[1], mode: .[2] })),
          source: { name: $src_name, sha256: $src_sha },
          license: "GPL-3.0",
          built_with: { go: $go, image: $image, script: "scripts/build-mole.sh", crewdeck_commit: $crewdeck_commit },
          built_at: $built_at
        }' > "$DEST_TMP/$name.manifest.json" || die $EXIT_BUILD "jq no pudo escribir el manifest de $arch"
done
ARCHES="${ARCHES# }"
[ -n "$ARCHES" ] || die $EXIT_BUILD "no se genero ningun paquete"

# ---- index.json ----
{
    for arch in $ARCHES; do printf '%s\t%s\n' "$arch" "mole-$PKG_VER-$OS-$arch.manifest.json"; done
} | jq -Rn --arg os "$OS" --arg version "$PKG_VER" '
    { format: 1, os: $os, version: $version,
      packages: [inputs | split("\t") | { arch: .[0], manifest: .[1] }] }' > "$DEST_TMP/index.json"

# ---- SHA256SUMS ----
(
    cd "$DEST_TMP"
    sums="$(for f in $(ls | LC_ALL=C sort); do printf '%s  %s\n' "$(sha256_file "$f")" "$f"; done)"
    printf '%s\n' "$sums" > SHA256SUMS
)

# ---- firma (D-17): minisign de Debian en contenedor ----
if [ -n "$SIGN_KEY" ]; then
    TTY_FLAG=""
    [ -t 0 ] && TTY_FLAG="-t"
    docker run --rm -i $TTY_FLAG -e DEBIAN_FRONTEND=noninteractive -e "B_UID=$(id -u)" -e "B_GID=$(id -g)" \
        -v "$SIGN_KEY":/key/minisign.key:ro -v "$DEST_TMP":/out debian:bookworm sh -c '
            set -e
            apt-get update -qq > /dev/null 2>&1
            apt-get install -y -qq minisign > /dev/null 2>&1
            minisign -S -s /key/minisign.key -m /out/SHA256SUMS -x /out/SHA256SUMS.minisig \
                -t "crewdeck core '"$OS $PKG_VER"'"
            chown "$B_UID:$B_GID" /out/SHA256SUMS.minisig' \
        || die $EXIT_BUILD "la firma con minisign fallo"
    [ -s "$DEST_TMP/SHA256SUMS.minisig" ] || die $EXIT_BUILD "no se genero SHA256SUMS.minisig"
fi

# ---- comprobaciones finales ----
(cd "$DEST_TMP" && for f in $(awk '{print $2}' SHA256SUMS); do
    [ "$(sha256_file "$f")" = "$(awk -v f="$f" '$2 == f { print $1 }' SHA256SUMS)" ] || exit 1
done) || die $EXIT_BUILD "SHA256SUMS no coincide con los ficheros"
for arch in $ARCHES; do
    m="$DEST_TMP/mole-$PKG_VER-$OS-$arch.manifest.json"
    jq -e '(.files | length) > 0 and .format == 1 and .archive.size > 0' "$m" > /dev/null \
        || die $EXIT_BUILD "manifest invalido: $m"
done

DEST="$OUT/core/$OS"
rm -rf "$DEST"
mkdir -p "$OUT/core"
mv "$DEST_TMP" "$DEST"
echo "build-mole: paquete $PKG_VER ($OS: $ARCHES) en $DEST" >&2
printf '%s\n' "$DEST"
DONE=1
