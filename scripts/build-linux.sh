#!/usr/bin/env bash
# build-linux.sh: compila el binario `crewdeck` estatico para Linux (musl, C-18) en Docker
# y lo deja en <out>/crewdeck-<ver>-linux-<arch>.tar.gz + <out>/SHA256SUMS.
#
#   scripts/build-linux.sh [--arch aarch64|x86_64|all] [--out <dir>] [--target-dir <nombre>]
#
#   --arch        por defecto `all` (aarch64 y x86_64; cada uno en su contenedor con
#                 --platform linux/<arq>, el x86_64 va emulado en un Mac arm64 y tarda mas).
#   --out         por defecto <repo>/dist.
#   --target-dir  CARGO_TARGET_DIR relativo a <repo>/target (por defecto `musl`, nunca `linux`:
#                 `target/linux` es de los tests del workspace).
#
# Contenido de cada archivo: carpeta raiz `crewdeck-<ver>-linux-<arch>/` con `crewdeck`
# (755) y los textos de licencia que existan en la raiz del repo (`LICENSE`, `NOTICE`);
# ficheros regulares, 644/755, dueno 0:0.
#
# Embebe solo si existen (option_env! en el codigo; si no existen, el binario se compila sin ellos):
#   keys/crewdeck-core.pub       -> CREWDECK_CORE_PUBKEY   (la linea de clave en base64, la que
#                                   empieza por `RW`, no el fichero entero)
#   scripts/release.env          -> CREWDECK_DEFAULT_SOURCE (linea CLAVE=valor; origen por
#                                   defecto de `crewdeck core`, p. ej. github:<dueno>/crewdeck)
#
# Salida: 0 bien; 2 uso o falta Docker; 30 falla la compilacion, el empaquetado o la comprobacion
# de que el binario es estatico.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO="$(cd "$SELF_DIR/.." && pwd -P)"
IMAGE="${CREWDECK_RUST_IMAGE:-rust:1-bookworm}"

die() {
    local code="$1"
    shift
    echo "build-linux: $*" >&2
    exit "$code"
}

sha256_file() {
    if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi
}

ARCH=all
OUT="$REPO/dist"
TARGET_NAME=musl
while [ $# -gt 0 ]; do
    case "$1" in
        --arch) [ $# -ge 2 ] || die 2 "--arch exige valor"; ARCH="$2"; shift 2 ;;
        --out) [ $# -ge 2 ] || die 2 "--out exige valor"; case "$2" in /*) OUT="$2" ;; *) OUT="$PWD/${2#./}" ;; esac; shift 2 ;;
        --target-dir) [ $# -ge 2 ] || die 2 "--target-dir exige valor"; TARGET_NAME="$2"; shift 2 ;;
        -h | --help) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d' >&2; exit 2 ;;
        *) die 2 "opcion desconocida: $1" ;;
    esac
done
case "$ARCH" in
    all) ARCHES="aarch64 x86_64" ;;
    aarch64 | x86_64) ARCHES="$ARCH" ;;
    *) die 2 "--arch: aarch64, x86_64 o all" ;;
esac
case "$TARGET_NAME" in
    linux) die 2 "--target-dir linux esta reservado a los tests del workspace" ;;
    '' | */* | .*) die 2 "--target-dir debe ser un nombre simple" ;;
esac
docker info > /dev/null 2>&1 || die 2 "docker no esta disponible"

VERSION="$(awk '/^\[/ { in_ws = ($0 == "[workspace.package]") } in_ws && /^version[ \t]*=/ { gsub(/.*=[ \t]*"|".*/, ""); print; exit }' "$REPO/Cargo.toml")"
[ -n "$VERSION" ] || die 2 "no se encontro la version del workspace en Cargo.toml"

# Embebidos opcionales.
ENV_ARGS=()
EMBEDS=""
PUB="$REPO/keys/crewdeck-core.pub"
if [ -f "$PUB" ]; then
    KEYLINE="$(grep -E '^RW[A-Za-z0-9+/=]+$' "$PUB" | head -1 || true)"
    [ -n "$KEYLINE" ] || die 2 "$PUB no tiene una linea de clave publica minisign (RW...)"
    ENV_ARGS+=(-e "CREWDECK_CORE_PUBKEY=$KEYLINE")
    EMBEDS="$EMBEDS clave-publica"
fi
RELENV="$SELF_DIR/release.env"
if [ -f "$RELENV" ]; then
    SRCLINE="$(sed -n 's/^CREWDECK_DEFAULT_SOURCE=\(.*\)$/\1/p' "$RELENV" | head -1 | sed 's/^"\(.*\)"$/\1/')"
    if [ -n "$SRCLINE" ]; then
        case "$SRCLINE" in
            *[[:space:]\'\"\`\$\;\&\|\<\>]*) die 2 "$RELENV: CREWDECK_DEFAULT_SOURCE con caracteres no permitidos" ;;
        esac
        ENV_ARGS+=(-e "CREWDECK_DEFAULT_SOURCE=$SRCLINE")
        EMBEDS="$EMBEDS origen-por-defecto"
    fi
fi
echo "build-linux: crewdeck $VERSION ($ARCHES); embebe:${EMBEDS:- nada}" >&2

SDE="$(git -C "$REPO" log -1 --format=%ct 2> /dev/null || true)"
[ -n "$SDE" ] || SDE="$(date +%s)"
mkdir -p "$OUT" "$REPO/target"

LICENSES=""
for f in LICENSE NOTICE; do [ -f "$REPO/$f" ] && LICENSES="$LICENSES $f"; done

for arch in $ARCHES; do
    case "$arch" in
        aarch64) PLATFORM=linux/arm64 ;;
        x86_64) PLATFORM=linux/amd64 ;;
    esac
    TRIPLE="$arch-unknown-linux-musl"
    NAME="crewdeck-$VERSION-linux-$arch"
    echo "build-linux: compilando $TRIPLE en $IMAGE ($PLATFORM)" >&2
    docker run --rm --platform "$PLATFORM" \
        -v "$REPO":/src -v "$OUT":/out -w /src -v crewdeck-cargo:/usr/local/cargo/registry \
        -e "CARGO_TARGET_DIR=/src/target/$TARGET_NAME" \
        -e CARGO_PROFILE_RELEASE_STRIP=symbols \
        -e "CC_${arch}_unknown_linux_musl=musl-gcc" \
        -e "B_UID=$(id -u)" -e "B_GID=$(id -g)" -e "B_SDE=$SDE" -e "B_NAME=$NAME" \
        -e "B_TARGET=$TARGET_NAME" -e "B_TRIPLE=$TRIPLE" -e "B_LICENSES=$LICENSES" \
        ${ENV_ARGS[@]+"${ENV_ARGS[@]}"} \
        "$IMAGE" bash -c '
            set -euo pipefail
            trap '"'"'chown -R "$B_UID:$B_GID" /src/target "/out/$B_NAME.tar.gz" 2> /dev/null || true'"'"' EXIT
            apt-get update -qq > /dev/null 2>&1
            apt-get install -y -qq musl-tools > /dev/null 2>&1
            rustup target add "$B_TRIPLE" > /dev/null 2>&1
            cargo build --release --locked -p crewdeck-cli --target "$B_TRIPLE"
            bin="/src/target/$B_TARGET/$B_TRIPLE/release/crewdeck"
            file "$bin"
            if readelf -d "$bin" 2> /dev/null | grep -q NEEDED; then
                echo "el binario no es estatico:" >&2
                readelf -d "$bin" | grep NEEDED >&2
                exit 1
            fi
            stage="$(mktemp -d)"
            mkdir "$stage/$B_NAME"
            install -m 755 "$bin" "$stage/$B_NAME/crewdeck"
            for f in $B_LICENSES; do install -m 644 "/src/$f" "$stage/$B_NAME/$f"; done
            tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$B_SDE" \
                -C "$stage" -cf - "$B_NAME" | gzip -n -9 > "/out/$B_NAME.tar.gz"
        ' || die 30 "fallo la compilacion o el empaquetado de $arch"
    [ -s "$OUT/$NAME.tar.gz" ] || die 30 "no se genero $OUT/$NAME.tar.gz"
done

# SHA256SUMS de todos los binarios de Crewdeck que haya en la carpeta (otros SO incluidos).
(
    cd "$OUT"
    sums="$(for f in $(ls crewdeck-*.tar.gz | LC_ALL=C sort); do printf '%s  %s\n' "$(sha256_file "$f")" "$f"; done)"
    printf '%s\n' "$sums" > SHA256SUMS
    cat SHA256SUMS
)
