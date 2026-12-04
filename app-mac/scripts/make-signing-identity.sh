#!/usr/bin/env bash
# make-signing-identity.sh: crea (una sola vez) el certificado de firma de código LOCAL «Crewdeck Local Signing».
#
#   scripts/make-signing-identity.sh [--keychain RUTA] [--name NOMBRE] [--password-env VAR]
#
# Por qué: con firma ad hoc (`codesign -s -`) la identidad del código es su hash (cdhash) y cambia en cada
# compilación, así que macOS (TCC) olvida el Acceso Completo al Disco. Con un certificado propio la identidad es
# «identificador + certificado» y no cambia entre compilaciones.
#
# Sin sudo. Por defecto usa el llavero de inicio de sesión. Con --keychain (llavero de pruebas) y
# --password-env (variable con su contraseña) todo corre sin diálogos; en el llavero de inicio de sesión
# macOS puede pedir UNA vez permiso a `codesign` para usar la clave (pulsa «Permitir siempre»; ver
# docs/signing.md). Es idempotente: si el certificado ya existe, no hace nada. Imprime el SHA-1 del certificado.
set -euo pipefail

name="Crewdeck Local Signing"
keychain=""
password_env=""
while [ $# -gt 0 ]; do
    case "$1" in
        --keychain) keychain="$2"; shift 2 ;;
        --name) name="$2"; shift 2 ;;
        --password-env) password_env="$2"; shift 2 ;;
        *) echo "make-signing-identity: opción desconocida: $1" >&2; exit 2 ;;
    esac
done
[ -n "$keychain" ] || keychain="$(security default-keychain | tr -d ' "')"

trust() {
    # Sin confianza para firma de código `codesign` no encuentra el certificado autofirmado. Ajustes del usuario
    # (no del sistema): macOS puede pedir contraseña o Touch ID. Sin sudo.
    security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$1"
}

existing="$(security find-certificate -c "$name" -Z "$keychain" 2>/dev/null | awk '/^SHA-1 hash:/ {print $3; exit}' || true)"
if [ -n "$existing" ]; then
    if ! security find-identity -v -p codesigning "$keychain" | grep -q "$existing"; then
        pem="$(mktemp)"
        security find-certificate -c "$name" -p "$keychain" > "$pem"
        trust "$pem"
        rm -f "$pem"
    fi
    echo "$existing"
    exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
# /usr/bin/openssl (LibreSSL): su PKCS#12 lo entiende `security import`; el openssl 3 de Homebrew no.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/cert.cnf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
p12pass="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$name" \
    -out "$work/id.p12" -passout "pass:$p12pass"
security import "$work/id.p12" -k "$keychain" -P "$p12pass" -T /usr/bin/codesign -T /usr/bin/security >/dev/null

trust "$work/cert.pem"

if [ -n "$password_env" ]; then
    # Llavero de pruebas con contraseña conocida: `codesign` puede usar la clave sin diálogo.
    security set-key-partition-list -S apple-tool:,apple: -s -k "${!password_env}" "$keychain" >/dev/null
fi

sha1="$(/usr/bin/openssl x509 -in "$work/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
echo "$sha1"
