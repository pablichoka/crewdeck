# patches/

Serie de parches de Crewdeck sobre el Mole oficial (`tw93/Mole`) que `crewdeck core update` aplica **en el cliente** (macOS, origen `github:tw93/Mole`). Nunca se instala un Mole oficial sin pasar por aquí.

- `macos/series.json`: orden de los parches, `level` (el `N` de `1.75.0+cd<N>`), fuzz máximo, `min_crewdeck` y las versiones de Mole contra las que se probó (`tested`: tag y commit). Cada parche dice qué cubre y qué contrato v1 sostiene.
- `macos/000N-*.patch`: los parches, en formato `git format-patch`; se aplican con `patch -p1`.

La serie viaja **embebida en el binario** (`core/src/pkg/patches.rs`, `include_bytes!`): funciona sin el repo. El manifiesto de cada instalación guarda el SHA256 de cada parche aplicado.

Los parches de `macos/` son idénticos a `vendor/patches/macos/` (los que `scripts/build-mole.sh` aplica al paquete propio); `core/tests/pkg_upstream.rs` lo comprueba. Si un parche cambia, se cambia en los dos sitios y se sube `level`.

Si un parche no aplica a una release nueva: `scripts/update-mole.sh patches [<tag>]` reproduce el conflicto y explica cómo regenerarlo. Detalle en `docs/update-mole.md` y en 12.11 de `docs/plan.md`.
