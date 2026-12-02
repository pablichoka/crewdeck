# Fixtures de `pkg` y `doctor` (R21)

**LAS CLAVES DE ESTA CARPETA SON DE PRUEBA.** `test.key`/`test.pub` y `other.key`/`other.pub` son
pares minisign generados con la biblioteca `minisign` (`KeyPair::generate_unencrypted_keypair`), sin
contraseña. No firman ni verifican nada real: la clave pública de producción (`keys/crewdeck-core.pub`,
D-17) no está en el repo y la secreta vive fuera de él.

- `test.*`: la «clave del binario» en los tests (`Env.pubkey`) y en los escenarios de Docker, donde el
  binario de prueba se compila con `CREWDECK_CORE_PUBKEY` = la línea `RW…` de `test.pub`.
- `other.*`: «firmado con otra clave» (escenario 4).
- `status.raw.json`: salida real de `mo status --json` en Debian (de `contracts/samples/`), para el
  `mo` falso de los tests.
- `support.rs`: construye paquetes falsos pero completos (`mo` es un script `sh`), sirve orígenes HTTP en
  `127.0.0.1` y firma con las claves de arriba. Lo incluyen con `#[path]` `pkg_*.rs` y `doctor_*.rs`.
