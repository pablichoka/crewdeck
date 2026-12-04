# Firma local de Crewdeck.app y Acceso Completo al Disco

## Por qué se pierde el permiso

macOS (TCC) liga el Acceso Completo al Disco (FDA) a la **identidad del código** de la app. Con firma ad hoc
(`codesign -s -`, lo que hacía `build-app.sh`) esa identidad es el *cdhash*, que cambia en cada compilación:
tras cada `build-app.sh` macOS ve «otra app» y olvida el permiso, y Crewdeck lo vuelve a pedir.

La solución es firmar siempre con el **mismo certificado**. El requisito designado queda así y no depende del
cdhash:

```
designated => identifier "io.github.pablichoka.crewdeck" and certificate leaf = H"<sha1 del certificado>"
```

(El identificador es el `CFBundleIdentifier` de `app-mac/Resources/Info.plist.in`. El ayudante `crewdeck` de
`Contents/Helpers/` se firma con `<identificador>.helper` y el mismo certificado. El helper no necesita su propio
permiso: lo lanza la app y macOS lo atribuye a la app como proceso responsable.)

## Crear la identidad (una sola vez, sin sudo)

```sh
app-mac/scripts/make-signing-identity.sh
```

Crea el certificado autofirmado de firma de código **«Crewdeck Local Signing»** (RSA 2048, 10 años, solo
`codeSigning`) en tu llavero de inicio de sesión con `/usr/bin/openssl` y `security`. Es idempotente: si ya existe,
imprime su SHA-1 y no hace nada. Después hay que marcarlo como de confianza para firma de código; `codesign` no usa
un certificado autofirmado que no lo sea:

```sh
security find-certificate -c "Crewdeck Local Signing" -p > /tmp/crewdeck-cert.pem
security add-trusted-cert -r trustRoot -p codeSign /tmp/crewdeck-cert.pem
```

### Diálogos que debes aceptar (no se pueden automatizar en tu llavero real)

1. **Al importar la clave** (`make-signing-identity.sh`): puede que macOS no pida nada.
2. **Al confiar en el certificado** (`add-trusted-cert`): macOS pide tu contraseña o Touch ID para cambiar los
   ajustes de confianza de **tu usuario** (no del sistema; no hace falta sudo).
3. **La primera vez que `codesign` use la clave** (`build-app.sh`): aparece «codesign quiere firmar usando la clave
   "Crewdeck Local Signing" de tu llavero». Pulsa **Permitir siempre** (con «Permitir» volverá a preguntar en cada
   compilación).

Comprueba que quedó bien:

```sh
security find-identity -v -p codesigning     # debe listar "Crewdeck Local Signing"
```

## Compilar y comprobar

```sh
app-mac/scripts/build-app.sh
codesign -dr - dist/app/Crewdeck.app          # no debe contener "cdhash"
```

`build-app.sh` imprime el requisito designado y **falla** si contiene `cdhash`. Sin la identidad firma ad hoc **con
aviso** (el permiso se perderá en cada compilación); con `CREWDECK_REQUIRE_SIGNING=1` falla en vez de avisar.
`CREWDECK_SIGN_IDENTITY` cambia el nombre del certificado.

## Conceder (o reparar) el Acceso Completo al Disco

1. Ajustes del Sistema → Privacidad y seguridad → **Acceso total al disco**.
2. Añade `Crewdeck.app` con **+** y activa el interruptor. Reabre la app.

**Cambiaste de firma** (de ad hoc a «Crewdeck Local Signing», o al revés) **o el permiso «ya no funciona» aunque
sigue activado**: la entrada guarda la identidad vieja. Quita Crewdeck de la lista con **−**, vuelve a añadirlo con
**+** y reabre la app. Solo hace falta una vez: con la identidad estable las siguientes compilaciones lo conservan.

La app lo detecta con una sonda real (abrir `~/Library/Safari` sin leer nada, también desde el ayudante con
`crewdeck doctor`, comprobación `full_disk_access`) y recuerda en `UserDefaults` que ya se concedió; no vuelve a
mostrar el aviso mientras la sonda diga «concedido».

## Probar sin tocar tu llavero

`make-signing-identity.sh --keychain RUTA --password-env VAR` crea la identidad en un llavero de pruebas y deja la
clave utilizable sin diálogo. `build-app.sh` con `CREWDECK_SIGN_KEYCHAIN=RUTA` añade ese llavero un momento a la
lista de búsqueda de `codesign` y la restaura al terminar. Hace falta también la confianza (`add-trusted-cert`,
arriba) y retirarla después con `security remove-trusted-cert`.
