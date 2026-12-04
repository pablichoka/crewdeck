#!/bin/sh
# install.sh: instala crewdeck y el Mole de esta maquina (C-17 v4). Un solo procedimiento: copia
# el binario a ~/.local/bin/crewdeck y llama a `crewdeck core update`, que verifica, prueba e
# instala el paquete de Mole igual que cualquier actualizacion posterior.
#
#   install.sh --from <carpeta|URL> [--alias | --no-alias] [--official-mole]
#   install.sh --uninstall [--purge-config]
#   install.sh --help
#
#   --from <origen>   carpeta (o file://) o URL con `crewdeck-<ver>-<so>-<arq>.tar.gz`,
#                     `SHA256SUMS` y `core/<so>/`. Sin --from se usa CREWDECK_DEFAULT_SOURCE de
#                     `release.env` si esta junto a este script.
#   --official-mole   solo macOS: en vez del paquete firmado de `<origen>/core/macos/`, instala el
#                     Mole de la ultima release oficial de tw93/Mole (`crewdeck core update`,
#                     origen github:tw93/Mole) con los parches de Crewdeck aplicados en esta
#                     maquina. Nunca se instala un Mole oficial sin parchear: si un parche no
#                     aplica o la prueba falla, Mole no se instala. Necesita red y `patch`.
#   --alias           crea ~/.local/bin/crd -> crewdeck (sin esto, pregunta solo con terminal;
#                     --no-alias no pregunta). No pisa un `crd` ajeno ni crea otro si `crd` ya
#                     resuelve en el PATH.
#   --uninstall       borra ~/.local/bin/crewdeck, `crd` si es su enlace y los datos
#                     (~/.local/share/crewdeck o $XDG_DATA_HOME/crewdeck, con todos los Mole).
#   --purge-config    con --uninstall, borra ademas ~/.config/crewdeck (config y token).
#
# Se niega a correr como root y no usa privilegios elevados en ningun paso. `http://` solo
# hacia localhost, 127.0.0.1 o [::1]. Para un repositorio privado: --from con una carpeta copiada.
#
# Salida: 0 bien (tambien si `crewdeck doctor` solo avisa); 1 fallo; 2 uso o root.
set -eu

die() {
    printf 'install.sh: %s\n' "$*" >&2
    exit 1
}

usage_error() {
    printf 'install.sh: %s\n' "$*" >&2
    printf 'uso: install.sh --from <carpeta|URL> [--alias|--no-alias] [--official-mole] | --uninstall [--purge-config]\n' >&2
    exit 2
}

FROM=""
ALIAS=ask
OFFICIAL=0
UNINSTALL=0
PURGE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --from)
            [ $# -ge 2 ] || usage_error "--from exige un valor"
            FROM="$2"
            shift 2
            ;;
        --official-mole) OFFICIAL=1; shift ;;
        --alias) ALIAS=yes; shift ;;
        --no-alias) ALIAS=no; shift ;;
        --uninstall) UNINSTALL=1; shift ;;
        --purge-config) PURGE=1; shift ;;
        -h | --help)
            sed -n '2,/^set -eu/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) usage_error "opcion desconocida: $1" ;;
    esac
done

[ "$(id -u)" -ne 0 ] || usage_error "no se ejecuta como root: usa tu usuario normal"
[ -n "${HOME:-}" ] || die "HOME no esta definido"
[ "$PURGE" -eq 0 ] || [ "$UNINSTALL" -eq 1 ] || usage_error "--purge-config solo va con --uninstall"
[ "$OFFICIAL" -eq 0 ] || [ "$UNINSTALL" -eq 0 ] || usage_error "--official-mole no va con --uninstall"

BIN_DIR="$HOME/.local/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/crewdeck"
CONFIG_DIR="$HOME/.config/crewdeck"

# ---------------------------------------------------------------------------------------------
# --uninstall

if [ "$UNINSTALL" -eq 1 ]; then
    case "$DATA_DIR" in
        */crewdeck) ;;
        *) die "ruta de datos inesperada: $DATA_DIR" ;;
    esac
    rm -f "$BIN_DIR/crewdeck"
    if [ -L "$BIN_DIR/crd" ]; then
        case "$(readlink "$BIN_DIR/crd")" in
            crewdeck | "$BIN_DIR/crewdeck") rm -f "$BIN_DIR/crd" ;;
        esac
    fi
    rm -rf "$DATA_DIR"
    [ "$PURGE" -eq 0 ] || rm -rf "$CONFIG_DIR"
    printf 'crewdeck desinstalado (%s%s).\n' "$DATA_DIR" "$([ "$PURGE" -eq 0 ] || printf ' y %s' "$CONFIG_DIR")"
    exit 0
fi

# ---------------------------------------------------------------------------------------------
# Plataforma y origen

case "$(uname -s)" in
    Linux) OS=linux ;;
    Darwin) OS=macos ;;
    *) die "sistema no soportado: $(uname -s)" ;;
esac
case "$(uname -m)" in
    aarch64 | arm64) ARCH=aarch64 ;;
    x86_64 | amd64) ARCH=x86_64 ;;
    *) die "arquitectura no soportada: $(uname -m)" ;;
esac

if [ -z "$FROM" ]; then
    SELF_DIR="$(cd "$(dirname "$0")" && pwd -P)"
    if [ -f "$SELF_DIR/release.env" ]; then
        FROM="$(sed -n 's/^CREWDECK_DEFAULT_SOURCE=//p' "$SELF_DIR/release.env" | head -n 1)"
    fi
fi
[ -n "$FROM" ] || usage_error "indica el origen: --from <carpeta|URL>"
case "$FROM" in
    github:*) die "install.sh no descarga de GitHub: baja la carpeta y usa --from <carpeta>, o --from <URL>" ;;
    file://*) FROM="${FROM#file://}" ;;
esac

case "$FROM" in
    https://*) KIND=url; PROTO=https ;;
    http://localhost | http://localhost[:/]* | http://127.0.0.1 | http://127.0.0.1[:/]* | http://\[::1\] | http://\[::1\][:/]*)
        KIND=url; PROTO=http ;;
    http://*) die "http:// solo se acepta hacia localhost, 127.0.0.1 o [::1]: usa https" ;;
    *://*) die "esquema no soportado en --from: $FROM" ;;
    *) KIND=dir ;;
esac

if [ "$KIND" = dir ]; then
    [ -d "$FROM" ] || die "$FROM no es una carpeta"
    FROM="$(cd "$FROM" && pwd -P)"
else
    FROM="${FROM%/}"
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/crewdeck-install.XXXXXX")" || die "no se pudo crear un directorio temporal"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

fetch() { # <nombre> <destino>
    if [ "$KIND" = dir ]; then
        [ -f "$FROM/$1" ] || die "falta $1 en $FROM"
        cp "$FROM/$1" "$2" || die "no se pudo copiar $1"
    elif command -v curl > /dev/null 2>&1; then
        if [ "$PROTO" = https ]; then
            curl -fsS --proto '=https' --proto-redir '=https' --max-redirs 5 -L -o "$2" "$FROM/$1" || die "no se pudo bajar $FROM/$1"
        else
            curl -fsS --proto '=http' -o "$2" "$FROM/$1" || die "no se pudo bajar $FROM/$1"
        fi
    elif command -v wget > /dev/null 2>&1; then
        if [ "$PROTO" = https ]; then
            wget -q -O "$2" "$FROM/$1" || die "no se pudo bajar $FROM/$1"
        else
            wget -q --max-redirect=0 -O "$2" "$FROM/$1" || die "no se pudo bajar $FROM/$1"
        fi
    else
        die "hace falta curl o wget para bajar de una URL (o usa --from <carpeta>)"
    fi
}

sha256_of() {
    if command -v sha256sum > /dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    elif command -v shasum > /dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d' ' -f1
    else
        die "hace falta sha256sum o shasum"
    fi
}

# ---------------------------------------------------------------------------------------------
# El binario: SHA256 contra el SHA256SUMS del origen, temporal y mv

fetch SHA256SUMS "$TMP/SHA256SUMS"
LINES="$(grep -E "^[0-9a-f]{64}  crewdeck-[A-Za-z0-9._-]+-$OS-$ARCH\.tar\.gz\$" "$TMP/SHA256SUMS" || true)"
[ -n "$LINES" ] || die "SHA256SUMS de $FROM no lista un crewdeck para $OS-$ARCH"
[ "$(printf '%s\n' "$LINES" | wc -l | tr -d ' ')" -eq 1 ] || die "SHA256SUMS lista varias versiones de crewdeck para $OS-$ARCH: deja una"
WANT="${LINES%%  *}"
ARCHIVE="${LINES#*  }"
ROOT="${ARCHIVE%.tar.gz}"

fetch "$ARCHIVE" "$TMP/$ARCHIVE"
[ "$(sha256_of "$TMP/$ARCHIVE")" = "$WANT" ] || die "el SHA256 de $ARCHIVE no coincide con SHA256SUMS: no se instala nada"

mkdir "$TMP/x"
tar -xzf "$TMP/$ARCHIVE" -C "$TMP/x" "$ROOT/crewdeck" || die "$ARCHIVE no contiene $ROOT/crewdeck"
if [ ! -f "$TMP/x/$ROOT/crewdeck" ] || [ -L "$TMP/x/$ROOT/crewdeck" ]; then die "$ROOT/crewdeck no es un fichero normal"; fi

mkdir -p "$BIN_DIR"
cp "$TMP/x/$ROOT/crewdeck" "$BIN_DIR/.crewdeck.$$" || die "no se pudo escribir en $BIN_DIR"
chmod 755 "$BIN_DIR/.crewdeck.$$"
mv -f "$BIN_DIR/.crewdeck.$$" "$BIN_DIR/crewdeck" || { rm -f "$BIN_DIR/.crewdeck.$$"; die "no se pudo instalar $BIN_DIR/crewdeck"; }
printf 'crewdeck instalado en %s/crewdeck (%s)\n' "$BIN_DIR" "$ROOT"

# ---------------------------------------------------------------------------------------------
# Alias opcional

own_alias() { [ -L "$BIN_DIR/crd" ] && case "$(readlink "$BIN_DIR/crd")" in crewdeck | "$BIN_DIR/crewdeck") true ;; *) false ;; esac; }

if [ "$ALIAS" = ask ] && [ -t 0 ] && [ -t 1 ] && ! own_alias; then
    printf 'Crear el alias crd -> crewdeck en %s? [s/N] ' "$BIN_DIR"
    read -r ANSWER || ANSWER=""
    case "$ANSWER" in s | S | si | SI | y | Y | yes) ALIAS=yes ;; *) ALIAS=no ;; esac
fi
if [ "$ALIAS" = yes ]; then
    if own_alias; then
        printf 'alias crd ya apunta a crewdeck\n'
    elif [ -e "$BIN_DIR/crd" ] || [ -L "$BIN_DIR/crd" ]; then
        printf 'install.sh: %s/crd existe y no es de crewdeck: no se toca\n' "$BIN_DIR" >&2
    elif command -v crd > /dev/null 2>&1; then
        printf 'install.sh: ya hay un `crd` en el PATH (%s): no se crea el alias\n' "$(command -v crd)" >&2
    else
        ln -s crewdeck "$BIN_DIR/crd" && printf 'alias crd creado\n'
    fi
fi

# ---------------------------------------------------------------------------------------------
# Mole: el mismo procedimiento que cualquier actualizacion

CODE=0
if [ "$OFFICIAL" -eq 1 ]; then
    [ "$OS" = macos ] || die "--official-mole solo existe en macOS: la release oficial de tw93/Mole no trae binarios para $OS"
    # Sin --from: `crewdeck core update` usa su origen por defecto en macOS (github:tw93/Mole)
    # o el `core_source` de config.toml, y parchea el Mole oficial antes de instalarlo.
    "$BIN_DIR/crewdeck" core update || CODE=$?
else
    CORE_FROM="$FROM/core/$OS/"
    "$BIN_DIR/crewdeck" core update --from "$CORE_FROM" || CODE=$?
fi
if [ "$CODE" -ne 0 ]; then
    printf 'install.sh: crewdeck esta instalado, pero Mole no (core update salio con %s). Nada se cambio en <datos>.\n' "$CODE" >&2
    exit 1
fi

DOCTOR=0
"$BIN_DIR/crewdeck" doctor || DOCTOR=$?
case "$DOCTOR" in
    0) ;;
    8) printf 'crewdeck doctor termino con avisos (codigo 8): revisalos arriba.\n' ;;
    *) printf 'install.sh: crewdeck doctor encontro errores (codigo %s).\n' "$DOCTOR" >&2; exit 1 ;;
esac

case ":${PATH:-}:" in
    *":$BIN_DIR:"*) ;;
    *) printf 'Anade %s a tu PATH para usar `crewdeck`.\n' "$BIN_DIR" ;;
esac
