# keys/

Aquí vive, si el usuario la genera, la **clave pública** con la que `crewdeck` verifica
la firma de los paquetes de Mole (`SHA256SUMS.minisig`, plan v4 12.6 y D-17):

```
keys/crewdeck-core.pub     # clave pública de minisign (se puede commitear)
```

- `scripts/build-linux.sh` la embebe en el binario (`CREWDECK_CORE_PUBKEY`) **solo si el
  fichero existe**. Con clave embebida, `crewdeck core` exige una firma válida; sin ella,
  acepta el origen sin firma y lo dice (`"signature": "unsigned"`).
- **Nunca** va aquí una clave secreta, una contraseña ni un token. La clave secreta vive
  fuera del repo (`~/.config/crewdeck-release/minisign.key`, permisos 600, con contraseña)
  y no se copia a GitHub ni a ninguna máquina de destino.
- Las claves de las pruebas son desechables, sin contraseña y se generan en el scratch de
  cada tarjeta o en `core/tests/fixtures/pkg/`; no se usan para publicar nada.

## Generarla (una vez, a mano; pide la contraseña, que solo conoce el usuario)

```sh
mkdir -p ~/.config/crewdeck-release
docker run --rm -it -v ~/.config/crewdeck-release:/k debian:bookworm sh -c \
  'apt-get update -qq && apt-get install -y -qq minisign && minisign -G -p /k/minisign.pub -s /k/minisign.key'
chmod 600 ~/.config/crewdeck-release/minisign.key
cp ~/.config/crewdeck-release/minisign.pub keys/crewdeck-core.pub
```

Después, `scripts/build-mole.sh <so> --package --sign ~/.config/crewdeck-release/minisign.key`
produce `SHA256SUMS.minisig`, y `scripts/build-linux.sh` compila `crewdeck` con la clave
embebida. Guarda una copia de la clave secreta fuera del Mac.
