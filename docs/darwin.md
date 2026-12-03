# Comprobar darwin y decisiones de v1 sobre el origen

## Comprobar que compila en macOS (D5)

Rust nativo en el Mac (`~/.cargo`, nivel usuario; no hace falta Xcode para `check`):

```sh
export PATH="$HOME/.cargo/bin:$PATH"
rustup target add aarch64-apple-darwin      # solo si falta; en el Mac nativo ya viene
cargo check --workspace --target aarch64-apple-darwin --locked
```

Resultado de R27 (macOS arm64, rustc estable): compila sin errores ni cambios en `Cargo.toml`/`Cargo.lock`
(`ureq` 2.12.1 y sus dependencias TLS incluidos). Docker (`rust:1-bookworm`) solo comprueba Linux; los tests de
`core` con `mo` real se ejecutan allí. `cargo test --workspace` también puede correrse nativo en el Mac.

## Verificación del paquete: SHA256SUMS sin minisign (D4)

v1 acepta el `SHA256SUMS` publicado en el mismo origen que el paquete, sin firma minisign. Eso protege contra
descargas corruptas, no contra un origen comprometido. `core_signature` de `doctor` avisa (`warn`) mientras no
haya clave. La firma minisign queda para más adelante: **D-17 sigue abierta**.

## Excepción de verificación en `core status` (D2)

`core status` no verifica el árbol con `SHA256SUMS` porque el plan limita ese comando a 2 peticiones (H-38) y
verificar sería una tercera. Es una excepción aceptada; detalle en `contracts/v1.md` y `contracts/core-package.md`.
