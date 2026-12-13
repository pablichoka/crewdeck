# Primera release (R28)

Lo prepara el Mac; **lo sube una persona** (ninguna tarjeta publica). Todo sale de `dist/release/`
(ignorado por Git). La clave pública de firma es `keys/crewdeck-core.pub` (`RWRgdhrRFil4VMhZgcA1fEfyCZvdUZszmy2MflnuOTfG5awC1/va5046`,
id `54782916D11A7660`) y está embebida en los binarios, junto con el origen por defecto `github:pablichoka/crewdeck`
(`scripts/release.env`, ignorado; plantilla en `scripts/release.env.example`).

La clave secreta (`~/.config/crewdeck-release/minisign.key`, 600) **no tiene contraseña** (decisión del controlador, uso local).
Para regenerarla con contraseña, sigue `keys/README.md` y reconstruye todo: cambia la clave pública y los binarios.

## Tres GitHub Releases (el nombre del tag lo fija `contracts/core-package.md` §12.4)

`crewdeck core update` con `github:pablichoka/crewdeck` lista las releases no borrador y elige la de tag `core-<so>-<ver>` más nueva.
Por eso hay **una release por SO**, con los assets **planos** (sin carpetas), tal cual salen de `dist/release/core/<so>/`.

| Tag | Título | Assets (nombres exactos, carpeta `dist/release/core/linux/`) |
|---|---|---|
| `core-linux-0.8.0-cd1` | Crewdeck core: Mole 0.8.0 modificado para Crewdeck | `mole-0.8.0-cd1-linux-aarch64.tar.gz`, `mole-0.8.0-cd1-linux-aarch64.manifest.json`, `mole-0.8.0-cd1-linux-x86_64.tar.gz`, `mole-0.8.0-cd1-linux-x86_64.manifest.json`, `mole-0.8.0-cd1-src.tar.gz`, `index.json`, `SHA256SUMS`, `SHA256SUMS.minisig` |
| `core-macos-1.75.0-cd1` | Crewdeck core: Mole 1.75.0 modificado para Crewdeck | `mole-1.75.0-cd1-macos-aarch64.tar.gz`, `mole-1.75.0-cd1-macos-aarch64.manifest.json`, `mole-1.75.0-cd1-src.tar.gz`, `index.json`, `SHA256SUMS`, `SHA256SUMS.minisig` (carpeta `dist/release/core/macos/`) |
| `v0.1.0` | Crewdeck 0.1.0 | `crewdeck-0.1.0-linux-aarch64.tar.gz`, `crewdeck-0.1.0-linux-x86_64.tar.gz`, `crewdeck-0.1.0-macos-aarch64.tar.gz`, `SHA256SUMS` (raíz de `dist/release/`) |

Mole fijado (`vendor/mole.lock`): macOS `V1.75.0` (9c8d45c), Linux `V0.8.0-linux` (ad94984); parches de `vendor/patches/<so>/`.
Los `SHA256SUMS` de las dos releases `core-*` están firmados (`SHA256SUMS.minisig`); el de `v0.1.0` no: los binarios se verifican
con ese `SHA256SUMS` y llegan por un canal que controla el usuario (`install.sh --from`).

Activa las releases inmutables del repo (H-39) **antes** de publicar. No subas nada más con esos tags.

## Reproducir

```sh
scripts/build-mole.sh linux --package --sign ~/.config/crewdeck-release/minisign.key --out dist/release/
scripts/build-mole.sh macos --package --sign ~/.config/crewdeck-release/minisign.key --out dist/release/
scripts/build-linux.sh --arch all --out dist/release
# macOS (nativo): CREWDECK_CORE_PUBKEY=<línea RW… de keys/crewdeck-core.pub> CREWDECK_DEFAULT_SOURCE=github:pablichoka/crewdeck \
#   CARGO_PROFILE_RELEASE_STRIP=symbols cargo build --release --locked -p crewdeck-cli --target aarch64-apple-darwin
# y empaquetar crewdeck + LICENSE + NOTICE en crewdeck-0.1.0-macos-aarch64.tar.gz (carpeta raíz del mismo nombre).
```

## Comprobación previa a subir (hecha con la R28)

`crewdeck core update --from dist/release/core/<so>/` (y por `http://127.0.0.1`) instala con «firma verified» y `crewdeck doctor` sale con 0
(Debian arm64 como no root y macOS nativo con `HOME`/`XDG_*` de scratch). Una firma alterada, un `SHA256SUMS` alterado y la ausencia de
`SHA256SUMS.minisig` se rechazan con salida 6 sin instalar nada. Tras publicar, `crewdeck core status` debe dejar de decir
`core_package_not_found`.

## Release de binarios `v0.2.0` (y siguientes)

Las releases son inmutables: se crea como **borrador**, se suben los assets, se descargan de vuelta y se comprueba su SHA256 contra `SHA256SUMS`, y solo entonces se publica (ya no se puede cambiar).
`cargo` del Mac está en `~/.cargo/bin` (no en el `PATH` de las tarjetas). Docker Desktop se arranca con `open -g -j -a Docker`.

```sh
scripts/build-linux.sh --arch all --out dist/release-0.2.0 --target-dir musl      # Docker, ~2 min
# macOS nativo (con CARGO_TARGET_DIR fuera del repo) y empaquetado igual que en la R28, con `tar --uid 0 --gid 0`
# SHA256SUMS de los tres .tar.gz; borrador -> subir assets -> verificar -> publicar (API de GitHub con la credencial de git)
```

`v0.2.0` publica `crewdeck-0.2.0-{macos-aarch64,linux-aarch64,linux-x86_64}.tar.gz` y `SHA256SUMS` (sin firma). La app de macOS no se publica: sin identidad de firma estable ni notarización.
`crewdeck core update --check` ya ve Mole 1.77.0 (`tw93/Mole`), que no está en `patches/macos/series.json`: hay que probar los parches (`scripts/update-mole.sh patches V1.77.0`) antes de usarlo.
