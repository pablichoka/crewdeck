---
tags:
  - proyecto/plan
estado: plan-ejecutable
version: 4
creado: 2026-11-30
autor: organizador-p (tarjeta t_2c4dfb8c)
nombre: Crewdeck
sustituye: "[[2026-11-30-crewdeck-plan-ejecutable-v3]]"
fuente: "[[Ayudantes - Plan CLI macOS y Linux con app de escritorio macOS]]"
---

# Crewdeck: plan ejecutable v4 (un backend Mole en macOS y Linux, sin sudo, paquetes de Mole con `crewdeck core` y `crewdeck doctor`)

> **Ejecución:** tablero Kanban `personal`, con `programador-p`, `tester-p` y `lector-p`, como mucho 4 tarjetas en paralelo por ola. El Orquestador crea las tarjetas a partir de la sección 8; este documento no crea ninguna.
>
> **Qué manda:** (1) las decisiones del usuario de las tarjetas t_179c9aed, t_4f90d923 y t_2c4dfb8c (sección 0); (2) el borrador `Ayudantes - Plan CLI macOS y Linux con app de escritorio macOS.md` (no se edita) en lo que no contradigan; (3) este plan. La v1 (`2026-11-30-ayudantes-plan-ejecutable.md`), la v2 (`2026-11-30-ayudantes-plan-ejecutable-v2.md`) y la v3 (`2026-11-30-crewdeck-plan-ejecutable-v3.md`) quedan intactas como histórico y dejan de ser la referencia. La carpeta de Obsidian sigue llamándose «Ayudantes (app Mac)» hasta que el usuario la renombre; si lo hace, las rutas de las fichas cambian solo en la carpeta.

**Objetivo:** un CLI `crewdeck` (alias opcional `crd`) en Rust, con un único core y un único backend (`MoleBackend`) que en macOS ejecuta el `mo` de la rama `main` de Mole y en Linux el `mo` de la rama `linux`, más una capa pequeña de mapeo a un contrato JSON propio y versionado (`schema_version`). El Mole de cada máquina llega como **paquete ya compilado** (`mole-<ver>-<os>-<arch>.tar.gz` + `manifest.json`) que se instala, actualiza y revierte con `crewdeck core status|update|rollback`, sin sudo y sin compilar en la máquina de destino; `crewdeck doctor` diagnostica la instalación en solo lectura. Solo macOS lleva GUI (app SwiftUI que llama al CLI). En Linux no hay GUI: el modo humano abre la TUI de Mole y `--json` es la vía para scripts.

**Arquitectura:** workspace Cargo `core` + `cli`. `core/src/backend/mole.rs` lanza `mo` (igual en los dos SO, sin `cfg` salvo la ruta por defecto); `core/src/backend/mole_map/` traduce la salida de cada `mo` al contrato. Las diferencias con upstream viven como parches pequeños en el repo (`vendor/patches/{macos,linux}/`) sobre commits fijados en `vendor/mole.lock`. **Desarrollo (Mac):** las versiones nuevas de Mole entran solo por `scripts/update-mole.sh` (P-13, sección 10), que usa `scripts/build-mole.sh --package` para producir paquetes por SO y arquitectura. **Ejecución (cada máquina):** `core/src/pkg/` descarga, verifica (SHA256 y firma si la hay), prueba e instala esos paquetes en `~/.local/share/crewdeck/mole-<ver>/` con un enlace `current` que se cambia de forma atómica (P-14, sección 12); `install.sh` usa ese mismo procedimiento. `core/src/doctor.rs` compone comprobaciones que ya existen en `pkg` y en el backend. La app Mac (`app-mac/`) queda fuera de Cargo y bloqueada.

**Protocolo de trabajo (obligatorio en cada tarjeta):**
- `antislop` activo en modo `during` (`~/.config/antislop/settings.json`). Sin rayas largas en textos. En la app, informe PASS/FAIL del Delivery Gate.
- `ponytail`: el menor cambio completo; antes de escribir algo, comprobar si Mole ya lo hace.
- `test-driven-development` pragmático: mapeos y parches con test sobre muestras reales; **una verificación consolidada por tarjeta**. RED/GREEN estricto no se pide.
- `ponytail-review`: revisión de solo lectura e independiente (`lector-p`) en R18 y R19.
- Copias: no hay repo todavía. Cuando exista (A-03), R4 copia este fichero a `docs/plan.md` sin cambios. Este perfil no escribe notas diarias ni avisos por bot; el enlace en la nota diaria queda para el usuario.

---

## Pendiente del usuario (sin responder a 30-11; nada de esto se da por concedido ni elegido)

| Id | Qué responde | Propuesta del plan | Tarjetas que bloquea |
|---|---|---|---|
| A-01 | ¿Se instala Rust (`rustup`, nivel usuario) en el Mac? | n/a | R17 entera; la parte macOS que ejecuta `crewdeck` en el Mac en R5, R8, R9, R20 y **R21** (`crewdeck core` y `doctor` en el Mac) |
| A-02 | ¿Se instala Xcode completo? | n/a | R10, R12, R14 (fase C) |
| A-03 | ¿Se crea `/Users/user/Developer/crewdeck` con `git init -b main` y se escribe en él, sin commits? | n/a | **R4** y todo lo que va detrás (R18, R5, R8, R15, R17, R20, R21, R19, R9). R1 y R2 pueden empezar sin ella (P-07) |
| A-04 | ¿Commits locales, uno por tarjeta? | n/a | Ninguna: sin ella se trabaja sin ramas (P-06) y nadie hace commit, tampoco R20 ni R21 |
| A-05 (texto ajustado en v4) | ¿Se crea el repo `crewdeck` en GitHub (visibilidad según D-16)? El fork de `tw93/Mole` sigue sin hacer falta (P-02). | n/a | Ninguna tarjeta; sin ella **no existe el origen por defecto** de `crewdeck core` (D-15) y solo vale `--from`/`core_source` |
| A-06 | ¿Push a remoto? | n/a | Ninguna tarjeta; igual que A-05 para el origen por defecto |
| A-07 | ¿Fusionar a `main`? | n/a | Ninguna (sin A-04 no hay ramas) |
| A-08 | ¿`--apply` real en el Mac? | Pruebas destructivas solo en Docker | Ninguna de la v1 |
| A-09 (nueva) | ¿Publicar releases en ese repo (crear la release y subir paquetes, `SHA256SUMS` y firma)? | Las publica el usuario a mano siguiendo `docs/update-mole.md` | Ninguna tarjeta; la prueba contra GitHub real de R9 queda `pendiente` sin A-05, A-06 y A-09 |
| D-03 | Distro y arquitectura del mini PC | Debian arm64 + Arch x86_64 | R9 (matriz final) y la matriz de muestras de R20. Los paquetes Linux se generan siempre para `aarch64` y `x86_64` |
| D-05 | JSON de `clean`/`optimize`: ¿parche en el fork o parseo de texto? | Parche (emisor de eventos), con datos de R1 y R2 | `clean`/`optimize --json` en R5; sin ella R5 los deja `unsupported` documentado |
| D-12 | Marcas de la tabla de recorte (7.2) | Niveles 0 y 1; sin marcas, conservar todo | El recorte de R8 (sin marcas no recorta) |
| D-13 | ¿Puede Mole pedir sudo en su TUI (modo humano)? | No | Ninguna (si dice que sí, se quita P-08 en modo humano) |
| D-14 | `crewdeck doctor` | **Cerrada por U-08:** entra en la v1 | n/a |
| D-15 | Origen por defecto de los paquetes de Mole | **Resuelta por U-09:** releases de GitHub del repo de Crewdeck (opción B) | n/a (su existencia depende de A-05, A-06 y A-09) |
| D-16 (nueva) | ¿Repo público o privado? Si es privado, ¿cómo descarga el mini PC? | **Público** (sin secretos en el mini PC). Si privado: token de solo lectura en `CREWDECK_GITHUB_TOKEN` o en `~/.config/crewdeck/github-token` con permisos 600 (12.5) | Nada del reparto. Sin decidir, R21 implementa los dos caminos y los prueba con un servidor simulado |
| D-17 (nueva) | ¿Se firma el `SHA256SUMS` de cada release con minisign? | **Sí** (12.6): clave secreta solo en el Mac y con contraseña, clave pública dentro de `crewdeck` | Nada del reparto. Sin decidir, R8 y R21 implementan la firma con claves de prueba y `crewdeck` sin clave pública embebida acepta paquetes sin firma con aviso |
| Interfaz y gráficos | Sección pendiente del borrador | n/a | Fase C |

## Cambios respecto a la v3

| v3 | v4 | Motivo |
|---|---|---|
| Mole llega a cada máquina con `install.sh`, que desempaqueta el archivo él mismo (C-17); Mole nuevo solo con una versión nueva de Crewdeck | **Paquetes de Mole** por SO y arquitectura con `manifest.json` (sección 12) y comandos `crewdeck core status`, `core update` y `core rollback`. Instalación en `~/.local/share/crewdeck/mole-<ver>/` con enlaces `current` y `previous`; cambio atómico solo si la prueba de humo pasa | U-07 |
| `install.sh` con su propia lógica de desempaquetado | `install.sh` copia el binario `crewdeck` y llama a `crewdeck core update --from <origen>`: un único procedimiento (C-17 v4). Pasa de R8 a R21 | U-07; una sola lógica que mantener |
| P-13: `update-mole.sh` deja archivos y muestras candidatos | P-13 se queda en el desarrollo y el ciclo produce además el **paquete candidato** con `build-mole.sh --package`; P-14 (nueva) es el lado de ejecución. `accept` sigue siendo lo único que toca `vendor/` | U-07 |
| D-14: `doctor` fuera de la v1 | **`crewdeck doctor`** en la v1, solo lectura, salida humana y `--json`, códigos 0/8/9 (12.9) | U-08 |
| Sin origen de descarga | Origen por defecto: releases de GitHub del repo de Crewdeck (D-15). Antes de A-05/A-06/A-09: `--from <carpeta\|URL>` y `core_source` en `config.toml`. Pruebas con servidor local de ficheros en Docker | U-09 |
| Sin firma | Verificación de SHA256 siempre; firma minisign del `SHA256SUMS` recomendada (D-17) | Riesgo de cadena de suministro |
| Sin fuente acompañando binarios | Cada release lleva `mole-<ver>-src.tar.gz` (commit de upstream + parches + `mole.lock` + instrucciones de compilación) y cada paquete un `CREWDECK-NOTICE.md` (12.7) | GPL-3.0 §5 y §6; `TRADEMARK.md` |
| `crewdeck --version` (alternativa de D-14) leía `vendor/mole.lock` al compilar | Lee el `manifest` del Mole **instalado** (`current`) en tiempo de ejecución | Con `core update` lo compilado y lo instalado pueden diferir |
| H-22 («`mo update` inerte») se daba por bueno en los dos SO | **H-36:** en macOS (`V1.75.0`) `mo update` **sí** actúa sobre el árbol desde el que se invoca. P-18 propone un parche de guarda de 2-3 líneas en `main` que R1 confirma | Contrastado en el código (sección 2) |
| A-05: fork de Mole en GitHub | A-05: repo `crewdeck` en GitHub; **A-09** nueva: publicar releases | El origen B lo necesita; el fork de Mole sigue sin hacer falta |
| R4: contrato y CLI sin `core` ni `doctor` | R4 fija en el contrato `core status`, `core update`, `core rollback`, `doctor`, los códigos 6 a 9, `SCHEMA_VERSION` y `--version`, y deja los subcomandos conectados a módulos vacíos | Congelar el contrato antes de repartir |
| R5 resolvía `mo` en `../share/crewdeck/mole/mo` | `<datos>/current/mo`, y expone `mole_command(mo, shim_dir)` y los mapeos para que R21 pruebe un árbol que aún no es `current` | Reutilizar sin duplicar |
| R8: compilación, `install.sh` y recorte | R8: compilación, **empaquetado** (`--package`, `--sign`), binario musl y recorte; sin `install.sh` | Rutas disjuntas con R21 |
| R20: prueba de no escalada con `install.sh --from` | Con el paquete candidato desempaquetado; y si ya existe el binario de R21, también `crewdeck core update --from <candidato>` | R20 y R21 en paralelo |
| R1 sin parche | R1 audita `update_mole` de `main` y propone `vendor/patches/macos/0001-no-self-update.patch` (P-18) | H-36 |
| R19 revisa R5, R8, R15 y R20 | También R21: orden de verificación, extracción segura, cambio atómico, rollback, token y no escalada | U-07 |
| 14 tarjetas (11 + 3) | **15 tarjetas (12 + 3)**: R21 nueva (justificación en 8) | U-07, U-08 |

Sin cambios: P-01 a P-12, tabla de recorte, ficha de R2 salvo la ruta del plan, veredictos de `update-mole.sh`, autorizaciones A-01 a A-08 sin marcar (solo cambia el texto de A-05), fase C bloqueada, olas A1 a A3 y primera fase (R1, R2, R4, R18).

## Cambios de la v3 respecto a la v2 (histórico)

| v2 | v3 | Motivo |
|---|---|---|
| Nombre provisional `ayudantes` (D-01 abierta) | **Crewdeck**: comando, binario, repo `~/Developer/crewdeck`, config `~/.config/crewdeck/config.toml`, datos `~/.local/share/crewdeck/…`, variable `CREWDECK_MOLE`, paquete `crewdeck-cli`, ramas locales `crewdeck` en los clones de Mole, volumen `crewdeck-cargo`, mensajes y fichas | U-05; D-01 cerrada |
| Sin alias | `crd` opcional: el instalador lo ofrece (enlace `~/.local/bin/crd`), no lo crea por defecto, no pisa un `crd` ajeno y `--uninstall` lo quita | U-05 |
| «Actualizar es otra tarjeta con sus muestras» (riesgos) | P-13, tarjeta **R20** (`scripts/update-mole.sh check\|linux\|macos\|accept`) y sección 10, texto de `docs/update-mole.md` | U-06 |
| La propuesta de partida reescribía `vendor/mole.lock` en el paso 1 | Todo el ciclo trabaja en `target/update-mole/<so>-<ref>/`; solo `accept`, tras confirmación del usuario, toca `vendor/` | Coherencia con «no sustituir nada hasta confirmación» |
| `golang:1.26` fijo | Imagen Go derivada del `toolchain` del `go.mod` del commit (hoy `go1.26.10`) | H-32; una versión nueva puede pedir otro Go |
| R8: `build-mole.sh <so>` | Además `--lock`, `--patches`, `--out` y código 20 si un parche no aplica; `install.sh --from <dir>` | R20 reutiliza el script sin editarlo |
| R5: tests de mapeo con `contracts/samples/` fijo | Raíz de muestras en `CREWDECK_SAMPLES` (por defecto `contracts/samples`) | R20 pasa el mapeo con muestras candidatas |
| R19 en B2 revisa R5, R8, R15; R9 en B3 | R19 revisa también R20 y pasa a B3; R9 pasa a B4 | Revisión independiente del script que cambia el Mole que se distribuye |
| H-27: la punta de `linux` va 1 commit por delante | Va **4** commits por delante | Recomprobado (H-29) |
| Fase C bloqueada también por D-01 | D-01 cerrada; siguen las demás condiciones | U-05 |
| 13 tarjetas (10 + 3) | **14 tarjetas (11 + 3)** | R20 |

Sin cambios: nombres provisionales de los cinco ayudantes (D-02), carpeta de Obsidian, ramas y tags de Mole, P-01 a P-12, tabla de recorte, fichas de la fase A salvo el nombre (y en R4, la recomprobación del nombre y los nombres de paquete), autorizaciones A-01 a A-08 sin marcar.

---

## 0. Decisiones del usuario que mandan (t_179c9aed, t_4f90d923 y t_2c4dfb8c)

| Id | Decisión | Consecuencia en el plan |
|---|---|---|
| U-01 | Un único core/backend en Rust para macOS y Linux. El backend de Linux es Mole rama `linux`, igual que el de macOS es Mole rama `main`. | Cierra D-10 de la v1. Desaparecen el backend nativo de Linux (R6/R7), su catálogo propio y la recon de `/proc`. |
| U-02 | Sudo no es un requisito. El CLI nunca se invoca con sudo ni lo pide. | Sustituye T-06. Política de privilegios en 3.2 (P-08 a P-10). |
| U-03 | Fork propio GPL-3.0: se puede recortar lo irrelevante para un mini PC o servidor. El usuario marca la tabla de la sección 7. | Tabla «recortar / conservar / decidir» con coste por nivel. No se recorta nada sin su marca. |
| U-04 (aclaración posterior, anula la parte de interfaz de U-03) | En Linux **se mantiene la TUI de Mole** (menús, selectores, teclas, colores). La única GUI del proyecto es la app SwiftUI de macOS. | El modo humano de `crewdeck` en Linux hace `exec` de `mo` con TTY, igual que T-04 en macOS. La TUI figura como «conservar» en la tabla. La ambigüedad TUI/GUI queda resuelta y no se abre como decisión. |
| U-05 (t_4f90d923) | Proyecto, app y binario se llaman **Crewdeck**; comando `crewdeck`; alias corto **`crd`**, que el instalador ofrece como opción (enlace `~/.local/bin/crd`) y `--uninstall` quita. `cdk` descartado (choca con el CLI de AWS CDK y la fórmula `cdk` de Homebrew). No cambian los nombres de los cinco ayudantes (D-02), la carpeta de Obsidian ni las ramas/tags de Mole. | Cierra D-01. Renombrado en todo el plan. R4 recomprueba la disponibilidad antes de crear nada (H-35). |
| U-06 (t_4f90d923) | Procedimiento sencillo para incorporar las últimas versiones de Mole al core de Crewdeck: `scripts/update-mole.sh`; ajustar el mapeo y subir `schema_version` es decisión humana; nada se sustituye ni se commitea sin confirmación explícita del usuario. | P-13, R20 y sección 10. |
| U-07 (t_2c4dfb8c) | **`crewdeck core`** en cada máquina: `core status` (versión y commit de Mole instalados, parches, plataforma y arquitectura, si hay versión nueva), `core update` (instala un paquete ya preparado para ese SO y arquitectura) y `core rollback` (vuelve a la anterior; siempre se conserva una). No se usan ni `mo update` (H-22) ni la release oficial (no lleva el parche de sudo). Nunca sudo. Nunca compilar en la máquina de destino. Flujo propuesto: obtener paquete + `manifest.json` + SHA256, verificar SHA256 y compatibilidad con `schema_version`, desempaquetar aparte, probar (`status --json`, `analyze --json`, sudo bloqueado), cambiar `current` de forma atómica solo si pasa y conservar la anterior. | P-14, P-15, sección 12, tarjeta R21; P-13 se divide (desarrollo frente a ejecución); `install.sh` usa el mismo paquete (C-17 v4). |
| U-08 (t_2c4dfb8c) | **`crewdeck doctor`** entra en la v1: diagnóstico de solo lectura, salida humana y `--json`, código 0 sin problemas y distinto con avisos o errores; reutiliza `core status` y el backend. | Cierra D-14. P-16, 12.9, R21. |
| U-09 (t_2c4dfb8c) | **Origen por defecto (D-15): releases de GitHub del repo de Crewdeck (opción B).** Solo en máquinas del usuario (Mac y mini PC); la redistribución GPL no le preocupa. Mientras no exista el remoto, el comando funciona con `--from <carpeta\|URL>` y `core_source`; credenciales y firma quedan como decisión abierta con recomendación. | Cierra D-15. P-17, 12.4 a 12.7, D-16, D-17, A-05 ajustada y A-09. |

## 1. Cambios de la v2 respecto a la v1 (histórico, siguen vigentes)

| v1 | v2 | Motivo |
|---|---|---|
| T-02: backend nativo en Linux; D-10 abierta | Un backend (`MoleBackend`), dos binarios de Mole | U-01 |
| T-06: `ssh -t host sudo crewdeck …` | `crewdeck` rechaza ejecutarse como root; nunca llama a sudo; los pasos de Mole que piden sudo se omiten y se informan como `needs_privileges` | U-02 y H-13 |
| D-11: `software` = apps en macOS, actualizaciones de paquetes en Linux | `software` = apps instaladas (vía `mo uninstall --list`) en los dos SO. Actualizaciones de paquetes de Linux: fuera de v1 | Un backend: Mole no gestiona actualizaciones (P-11) |
| `optimize` en Linux = `unsupported_on_platform` | `optimize` en Linux = `mo optimize` (no usa sudo, tiene `--dry-run`) | H-12 |
| P-02: `vendor/mole` como un clon/submódulo | `vendor/mole.lock` con dos commits fijados + `vendor/patches/{macos,linux}/` aplicados en la compilación; dos clones de trabajo locales | P-02 revisada (3.2) |
| C-02: catálogo `pkg_cache` propio | Se borra: lo hace Mole (`paccache -rk2`, `apt-get autoclean`, `journalctl --vacuum-time=2weeks`), y con U-02 esos pasos se omiten | U-01, U-02 |
| C-08: código 3 para `--apply` parcial por root | Omitir un paso privilegiado **no** es fallo: sale 0 con `needs_privileges`. Código 3 solo si nada de lo pedido se pudo hacer por privilegios | Sin sudo, casi todo `clean` real en apt/pacman sería «parcial»; un 3 permanente no informa |
| R2 (lector): recon `/proc`, D-10, licencias | R2 (programador): recon, muestras y parche «sin sudo» de Mole Linux en Docker. Licencias pasan a R15 | Hay que compilar y parchear; las licencias solo las necesita el clasificador |
| R6 backend Linux, R8 instalador, R9 con `sshd` y `sudo` | R5 único backend para los dos SO; R8 instalador + compilación de Mole + recorte marcado; R9 sin `sshd` ni sudo | U-01, U-02 |
| 14 tarjetas | 13 tarjetas (10 repartibles, 3 bloqueadas) | Sección 8 |

Sin cambios: contrato propio versionado, vista previa por defecto y `--apply` para lo destructivo, fase 0 con muestras reales (solo lectura o `--dry-run`), pruebas destructivas solo en Docker, R15 (clasificador), fase C bloqueada, autorizaciones A-01 a A-08 sin marcar.

## 2. Contraste con la realidad (comprobado el 30-11-2026)

Leído en clones temporales de solo lectura: rama `linux` (HEAD `572704022a37`, 28-11-2026; tag `V0.8.0-linux` = `ad94984393f3`, 27-11-2026, VERSION 0.8.0) y tag `V1.75.0` de `main` (`9c8d45cfa256`). H-01 a H-10 de la v1 siguen valiendo salvo H-01 (reinterpretado por U-01) y la parte de H-10 sobre `platform/linux`.

| Id | Hecho | Evidencia (rama `linux` salvo indicación) | Qué cambia |
|---|---|---|---|
| H-11 | Mole Linux sale con error si `EUID=0` en `mole` y en `clean`, `optimize`, `uninstall`, `purge`, `update` y `remove`. | `mole:6-9`, `lib/core/common.sh:14-19` (`mole_refuse_root`), `bin/*.sh` | `crewdeck` también rechaza root (P-10). El tag `V1.75.0` de `main` hace lo mismo (`mole:10`, `bin/clean.sh:10`). |
| H-12 | `mo optimize` en Linux no usa sudo; con `--dry-run` no cambia nada. Tareas: fuentes, lanzadores, iconos, autostart, servicios fallidos, paquetes huérfanos/pacnew/apt, bases de datos de navegador, TRIM, gestión de energía, permisos del home, enlaces rotos. | `bin/optimize.sh:8, 165-205`; `lib/optimize/tasks.sh:11` | `optimize` pasa a soportarse en Linux. |
| H-13 | Sudo en Linux solo en: `clean` (`paccache -rk2`, `apt-get autoclean`, `journalctl --vacuum-time=2weeks`) y `uninstall` (pacman, apt, snap, Flatpak de sistema). Todo pasa por `mole_sudo_ready`, que **sin TTY y sin sesión sudo devuelve 1 sin preguntar**. Pero si `sudo -n true` funciona (NOPASSWD o sesión sudo reciente), escala **sin preguntar**, también sin TTY. | `lib/core/common.sh:29-61`; `bin/clean.sh:596-640, 740-760, 766-880`; `bin/uninstall.sh:605-731` | Sin un bloqueo explícito, U-02 no está garantizado (P-08). |
| H-14 | Con los pasos privilegiados omitidos, `clean` imprime `<Package cache…> · skipped without sudo` y `uninstall` imprime `Needs admin access, not removed: <ids>`. En `--dry-run`, los pasos de sistema **se miden sin sudo** (`paccache -dk2`, `apt-get -s autoclean`, `journalctl --disk-usage`). | `bin/clean.sh:752-753, 775, 834, 813`; `bin/uninstall.sh:729-731` | La vista previa puede informar de lo que liberaría un admin, marcado `needs_privileges`. |
| H-15 | `status --json`: `collected_at`, `host`, `platform`, `uptime`, `uptime_seconds`, `procs`, `hardware{model,cpu_model,total_ram,disk_size,os_version}`, `health_score`, `health_score_msg`, `restart_reason` (omitempty), `cpu`, `gpu[]`, `memory`, `disks[]`, `trash_size`, `trash_approx`, `disk_io`, `network[]`, `network_history`, `proxy`, `batteries[]`, `peripherals[]`, `thermal`, `sensors[]`, `top_processes[]`, `top_apps[]`, más campos de procesos/zombis/alertas. Sin TTY en stdout cambia a JSON solo. Tiene `--watch` (NDJSON continuo). | `cmd/status/metrics.go:63-106`, `cmd/status/main.go:26-44, 394` | Coincide con la tarjeta. Discrepancia a comprobar: `SYNC.md` dice que los periféricos en Mac salen «solo en JSON», o sea que `peripherals` también existiría en macOS. R1 lo confirma con muestra. `--watch` se anota para la app, sin uso en v1. |
| H-16 | `analyze --json`: `scan_status`, `path`, `overview`, `entries[]{scan_status,name,path,size,is_dir,insight?,cleanable?,last_access?,mounted?}`, `large_files[]{name,path,size}`, `total_size`, `total_files`. Sin ruta, analiza la vista general anclada en `/`. | `cmd/analyze/json.go:17-43`, `cmd/analyze/main.go:87-104` | P-03 se mantiene (`$HOME` explícito). |
| H-17 | `uninstall --list` en Linux (JSON cuando stdout no es TTY): `name`, `uninstall_name`, `source`, `kind` (pacman, aur, apt, snap, flatpak, webapp, tui, appimage, orphan), `size` (texto), `size_kb`, `last_used`, `last_used_epoch`. En macOS (v1, H-03): `name`, `bundle_id`, `source`, `uninstall_name`, `path`, `size`. | `bin/uninstall.sh:185-211` | Mapeo propio por SO (C-14). |
| H-18 | Sin TTY: `uninstall` real exige `--yes`; `purge` real exige `--yes` o `--dry-run`; apt y flatpak conservan su confirmación (sin `-y`), y fuera de terminal flatpak responde «n». | `bin/uninstall.sh:922-926`, `bin/purge.sh:278-279`, `SYNC.md` (fila de Flatpak) | `software --apply` sin TTY solo puede con Flatpak de usuario, AppImage, webapps y restos. Lo demás pide root (P-09). |
| H-19 | Colores: se apagan con `NO_COLOR`, `TERM=dumb` o stdout que no es terminal. | `lib/core/base.sh:15-21` | La salida sin TTY ya es texto plano. |
| H-20 | `scripts/build-release.sh` genera `mole-<ver>-linux-{x86_64,aarch64}.tar.gz` + `SHA256SUMS.txt` con `CGO_ENABLED=0` para las dos arquitecturas, y solo empaqueta `mole`, `mo`, `install.sh`, `VERSION`, `LICENSE`, `README.md`, `bin/*.sh`, `lib/` y los tres binarios Go. Necesita `go` (toolchain `go1.26.10`, `go.mod`). | `scripts/build-release.sh`, `go.mod:3-5` | Se compila en Docker `golang:1.26`. Docs, imágenes y tests ya no se distribuyen: «no empaquetar» no aporta nada más. |
| H-21 | El `install.sh` de Linux instala siempre en `$XDG_DATA_HOME/mole` (o `~/.local/share/mole`) y enlaza `mo` y `mole` en `~/.local/bin`. Acepta `--archive` + `--sums` locales. | `install.sh:38-41, 63-72, 350-420` | No cumple «un único binario `crewdeck`»: el instalador de Crewdeck desempaqueta el archivo él mismo (C-17). |
| H-22 | `mo update` se niega a actuar si el árbol no es `$XDG_DATA_HOME/mole` (`mole_runs_installed_tree`), y el aviso de actualización solo sale en ese árbol. | `bin/update.sh:31-38`, `lib/core/base.sh:171-177`, `SYNC.md` (fila update) | Instalado en `~/.local/share/crewdeck/mole`, `update` queda inerte: no sustituye el Mole recortado por el oficial. |
| H-23 | La lista negra de `clean` (`$XDG_CONFIG_HOME/mole/whitelist`) admite etiquetas de regla o rutas; lo que está en ella se salta también en `--dry-run`. `--gpu-shaders` es opcional y sin él no se tocan cachés de GPU. | `lib/clean/whitelist.sh:1-60`, `bin/clean.sh:15-31` | Nivel 0 de recorte sin tocar código (sección 7). El fichero es compartido con un Mole oficial que el usuario instale aparte. |
| H-24 | Casi todo lo «de escritorio» se autodetecta: reglas de caché solo si existe la carpeta; Flatpak/Snap/apt/pacman solo si está el comando o el directorio; fuentes solo con `fc-cache`. | `bin/clean.sh:562-572`, `lib/optimize/tasks.sh:98-103`, `lib/clean/rules.sh` | En un servidor sin escritorio, la mayoría de candidatos a recortar ya no hacen nada. El recorte da poco y tiene coste de mantenimiento. |
| H-25 | `main` (`V1.75.0`) tiene una capa de sudo más amplia: `lib/core/sudo.sh` (`request_sudo_access`, `ensure_sudo_session`), 14 sondas `sudo -n true`/`sudo -v` en 27 ficheros, y un gancho de test `MOLE_TEST_NO_AUTH` solo en `ensure_sudo_session`. | `lib/core/sudo.sh:120-396`, `lib/core/app_protection.sh:2968`, `lib/core/log.sh:500` | En macOS un parche por variable sería más invasivo; por eso la garantía común es un `sudo` falso en el `PATH` (P-08). R1 audita las llamadas. |
| H-26 | Upstream ya usa un «shim» en el `PATH` en su CI para responder a flatpak. | `SYNC.md`, fila de Flatpak | Precedente para P-08. |
| H-27 (corregido en v3) | El `HEAD` de `linux` (`57270402`) va **4** commits por delante de `V0.8.0-linux`: `c2e71f04` (ledger), `707eac0a` (`analyze`: total del JSON sin contar dos veces filas solapadas), `29c0a384` (`analyze`: Old Downloads) y `57270402` (`purge --paths`). La v2 decía 1. | `git log V0.8.0-linux..linux` (30-11) | Se fija el tag de release, como P-01 en macOS. |

**Contraste de la v3 (30-11-2026, `git ls-remote` y clones de solo lectura en el scratch del organizador):**

| Id | Hecho | Evidencia | Qué cambia |
|---|---|---|---|
| H-28 | En el mismo repo conviven tags `V<x.y.z>` (macOS), `V<x.y.z>-linux` y `V<x.y.z>-windows`, y los de Windows usan la misma escala que macOS (`V1.37.0-windows`). Unos tags son anotados (`V0.1.0-linux` a `V0.4.0-linux`) y otros ligeros (`V0.5.0-linux` en adelante). | `git ls-remote --tags https://github.com/tw93/Mole`; `git for-each-ref refs/tags/V*-linux` | `update-mole.sh` filtra con expresiones exactas (`^V[0-9]+\.[0-9]+\.[0-9]+$` y `^V[0-9]+\.[0-9]+\.[0-9]+-linux$`), pela el tag a su commit (`^{commit}`) y comprueba que el commit pertenece a la rama del SO. Un `V*` sin filtro elegiría tags de Windows. |
| H-29 | A 30-11 no hay tag más nuevo que los fijados: `V1.75.0` es el último de macOS (`main` en `c6f5d7eb`, por delante del tag) y `V0.8.0-linux` el último de Linux (`linux` en `57270402`). | `git ls-remote` | La aceptación de R20 se prueba contra la punta de `linux` (sin tag) salvo que salga un tag nuevo antes. |
| H-30 | El cambio `707eac0a` altera el **significado** de `total_size` en `analyze --json` (ya no suma filas contenidas en otras) sin cambiar nombres ni tipos de campos. | `git diff V0.8.0-linux linux -- cmd/analyze/json.go` (función `overviewTotalSize`) | Comparar solo campos y tipos no basta: el informe de R20 lista también los commits que tocan los productores de JSON y las etiquetas de texto (lista de vigilancia). |
| H-31 | `scripts/build-release.sh` exige que `VERSION` coincida con `x.y.z`; en la punta de `linux` `VERSION` sigue en `0.8.0`, así que compilar la punta produce archivos con el mismo nombre que la release. `SHA256SUMS.txt` lo genera el propio script sobre nuestros archivos. | `scripts/build-release.sh:9-19, 58` | El informe nombra la versión como `0.8.0+<commit7>`. Los `SHA256SUMS` no se comparan con los de la release oficial (llevamos parches): se comprueban con `sha256sum -c` y se anotan. |
| H-32 | `go.mod` de `V1.75.0` y de `linux`: `go 1.26.0` y `toolchain go1.26.10`. | `go.mod:3-5` en los dos | La imagen de compilación se deriva del `toolchain` (`golang:1.26.10-bookworm`); sin `toolchain`, de `go`. |
| H-33 | La rama `linux` lleva `docs/ledger.md` con una tabla «Releases» por tag (fecha, commit, contenido, verificación hecha por el mantenedor). `main` no tiene ledger (`docs/` trae `incidents.md`, `SECURITY_DESIGN.md`, `weekly-audit.md`). | `docs/ledger.md` en `linux` | `check` y el informe muestran las filas nuevas del ledger para Linux; para macOS, `git log --oneline` acotado a las rutas vigiladas. |
| H-34 | Desde `V0.5.0-linux` existe `mo update --nightly` (instala la punta de `linux` compilando Go). La guarda `mole_runs_installed_tree` va **antes** de ese camino, así que también queda inerte fuera de `~/.local/share/mole`. En la punta, `lib/` y `bin/` siguen con 69 líneas que mencionan `sudo`, igual que en el tag. | `bin/update.sh:10-45`; `git grep -c sudo` en los dos commits | H-22 sigue valiendo con `--nightly`. El informe de R20 compara esas líneas entre versiones y vuelve a comprobar la guarda. |
| H-35 | Nombre: `crewdeck` libre en crates.io (404) y en Homebrew (fórmula y cask, 404). `crd`: sin fórmula ni cask en Homebrew, pero **el crate `crd` existe** en crates.io; no afecta porque `crd` es solo un enlace, no un paquete. GitHub: 40 repos con «crewdeck» en el nombre, el de más estrellas con 4. Ni `crewdeck` ni `crd` están en el `PATH` del Mac. | API de crates.io, `formulae.brew.sh/api`, búsqueda de GitHub, `command -v` (30-11) | Nada cambia. R4 lo recomprueba antes de crear el repo; no se reserva nada en ningún registro. |

**Contraste de la v4 (30-11-2026, clones de solo lectura de la v3 en el scratch del organizador, `git ls-remote`, páginas de releases y documentación de GitHub):**

| Id | Hecho | Evidencia | Qué cambia |
|---|---|---|---|
| H-36 | **En macOS `mo update` no es inerte.** En `V1.75.0`, `update_mole` solo se desvía para Nix y Homebrew; en el resto resuelve el `mole` invocado (`MOLE_ENTRY_SCRIPT`) y actualiza **ese** directorio. Si el directorio no es escribible usa sudo (`use_sudo=true`); en un árbol del usuario, como el de Crewdeck, no lo necesita y lo sobrescribiría con el Mole oficial, sin parches. Además el menú principal (`mo` sin argumentos) llama a `check_for_updates` (consulta de red con caché en `~/.cache/mole`). La guarda `mole_runs_installed_tree` de H-22 existe solo en la rama `linux`. | `lib/manage/update.sh:73-86, 711-725, 975-990, 1240-1300`; `mole:315-322, 430-437` | H-22 vale solo para Linux. P-18: parche de guarda en `main` que R1 confirma y prueba. Crewdeck no expone `update` en ningún SO y no pone `mo` en el `PATH` (C-17). `doctor` comprueba la guarda (12.9). |
| H-37 | Releases oficiales. `V0.8.0-linux`: `mole-0.8.0-linux-aarch64.tar.gz` (4,18 MB), `mole-0.8.0-linux-x86_64.tar.gz` (4,62 MB) y `SHA256SUMS.txt`, cada archivo con una carpeta raíz. `V1.75.0`: solo binarios Go sueltos (`analyze-darwin-{amd64,arm64}`, `status-darwin-{amd64,arm64}`), `binaries-darwin-*.tar.gz` y `SHA256SUMS`; **sin scripts**. El `install.sh` de `main` descarga `<binario>-darwin-<arch>` de la release (`install.sh:1389-1390`) y `bin/analyze.sh` busca `bin/analyze-go` (`bin/analyze.sh:9`). Los binarios darwin de release se compilan con Go puro (`Makefile:61-70`, objetivos `release-arm64` y `release-amd64`). GitHub muestra el `sha256` de cada asset. | `github.com/tw93/Mole/releases/expanded_assets/{V0.8.0-linux,V1.75.0}`; `Makefile`, `install.sh`, `bin/analyze.sh` de `V1.75.0` | El paquete Linux se monta a partir de la salida de `build-release.sh` (H-20). El de macOS se monta a partir del árbol del commit (`mole`, `mo`, `bin/`, `lib/`) más `bin/analyze-go` y `bin/status-go` compilados en Docker con `GOOS=darwin` (R1 confirma el árbol mínimo en su prueba de reubicación). Los dos llevan nuestro formato (12.2). |
| H-38 | Descarga desde GitHub. Para repos **privados**, `browser_download_url` (`github.com/<o>/<r>/releases/download/…`) no acepta tokens de grano fino; hay que usar `GET api.github.com/repos/<o>/<r>/releases/assets/<id>` con `Accept: application/octet-stream`, que responde 200 o 302 a otra máquina; el token de grano fino necesita solo «Contents: read». Sin autenticar, la API admite 60 peticiones por hora e IP: el 30-11 esta máquina recibió `API rate limit exceeded` tras unas pocas consultas. | docs.github.com/rest/releases/assets; issue `integrations/terraform-provider-github#3324`; prueba con `curl` (30-11) | Un único camino para público y privado: la API de releases. Token opcional, solo para `api.github.com`, nunca reenviado tras una redirección a otra máquina (12.5). Un 403 por límite se informa como `core_source_unavailable` con el motivo. |
| H-39 | GitHub tiene **releases inmutables** (disponibles para todos desde el 28-10-2025): bloquean tag y assets tras publicar y generan atestaciones en formato Sigstore que se verifican con `gh release verify` / `verify-asset`. | github.blog/changelog/2025-10-28-immutable-releases-are-now-generally-available; cli.github.com/manual/gh_release_verify | Se recomienda activarlas en el repo (gratis), pero la verificación de `crewdeck` no depende de ellas: exigiría `gh` o herramientas Sigstore en el mini PC y no protege si alguien publica una release **nueva** con la cuenta robada (12.6). |
| H-40 | Piezas disponibles: crates `minisign-verify` 0.3.0 (MIT, solo verificación), `minisign` 0.10.0 (firma, para tests), `ureq` 3.5.2, `sha2` 0.11.2, `tar` 0.4.46, `flate2` 1.1.11; paquete `minisign` 0.11 en Debian bookworm; imagen `golang:1.26.10-bookworm` publicada. | API de crates.io, sources.debian.org, Docker Hub (30-11) | La verificación cabe en `crewdeck` sin dependencias en la máquina de destino; la firma se hace en un contenedor Debian (12.6). R21 fija versiones al añadirlas. |
| H-41 | `TRADEMARK.md` (igual en `main` y `linux`): un fork publicado debe usar nombre e icono propios, no insinuar respaldo de Mole ni usar el nombre para un producto de pago o competidor. «Mole for Mac» (mole.fit) es un producto aparte. `LICENSE`: GPL v3. | `TRADEMARK.md`, `LICENSE` | Los paquetes y releases se llaman `mole-<ver>-…` porque contienen Mole, pero la release es «Crewdeck core», el aviso dice que es una versión modificada y sin relación con el proyecto Mole, y da crédito y enlace (12.7). |
| H-42 | Sigue sin haber tags más nuevos: `V1.75.0` y `V0.8.0-linux` son los últimos; puntas `main` `c6f5d7eb` y `linux` `57270402`, iguales que en H-29. | `git ls-remote` (30-11, tarde) | Nada cambia: la prueba «a un paquete nuevo» de R21 usa un paquete construido desde la punta de `linux` (versión `0.8.0-g5727040-cd1`). |

**Correcciones vigentes de la v1:** C-01 (sin Go en el Mac), C-04 (`--purge-config`), C-06 (muestras con `MO_NO_OPLOG=1`, con y sin TTY), C-07 (`Option` y `ItemStatus`), C-09 (dependencias y `cli/` solo en R4, sin `walkdir`; **excepción v4:** R21 añade sus dependencias a `core/Cargo.toml` en la ola B2, en la que nadie más toca ese fichero), C-11 (generador en Docker), C-12 (abortar ante prompt de sudo). **Retiradas:** C-02 (catálogo propio), C-10 (reparto v1) y, en la v4, **C-05** (instalador del fork con `--prefix` en macOS): macOS también recibe Mole como paquete (C-17 v4); R1 sigue comprobando si `install.sh --prefix` enlaza `mo`, solo como dato. **C-03 y C-08** se reescriben abajo.

**Correcciones nuevas:**

| Id | Corrección | Motivo |
|---|---|---|
| C-03 (v2) | `software --json` en los dos SO: vista previa con `mo uninstall --list`. `software --apply` existe en los dos SO con `mo uninstall --yes <uninstall_name>…` (sin TTY) y queda sujeto a D-05 solo para el detalle del resultado. | H-17, H-18 |
| C-08 (v2) | Un paso que requiere root se informa como `ItemStatus::Skipped` con `detail = "needs_privileges"` y `data.needs_privileges = true`. Sale con 0 si el resto fue bien; con 3 solo si **ningún** elemento pedido se pudo hacer por privilegios (p. ej. `software --apply app:firefox` instalado con apt). | U-02, H-14 |
| C-13 | `status`: los campos solo de Linux (`restart_reason`, `peripherals`, `top_apps`) y los que el colector puede dejar vacíos son `Option` en el contrato. `hardware` se publica como objeto con los cinco campos de H-15 como `Option<String>`, porque su contenido cambia por SO. | H-15 |
| C-14 | `software`: `id = "app:<uninstall_name>"` en los dos SO. Campos: `name`, `source`, `size_bytes: Option<u64>` (Linux `size_kb * 1024`; macOS según la muestra de R1), `last_used: Option<i64>` (Linux `last_used_epoch`, `null` si 0), `needs_privileges: bool` (Linux: `kind` en pacman, aur, apt, snap o Flatpak de sistema; macOS: lo que R1 encuentre). | H-17, H-18 |
| C-15 | `optimize` en Linux soportado como en macOS: modo humano `exec mo optimize [--dry-run]`; `--json` según D-05. | H-12 |
| C-16 | Los pasos de sistema medidos en `--dry-run` (H-14) se listan en la vista previa con `needs_privileges`. Etiquetas a reconocer en Linux: `Package cache, older versions`, `Package cache, old package files`, `Journal logs older than 2 weeks`; R2 confirma la lista con muestras. | H-14 |
| C-17 (v4) | Instalación en los dos SO, **un único procedimiento**: `install.sh` copia `crewdeck` a `~/.local/bin/crewdeck` (comprueba su SHA256 contra el `SHA256SUMS` de la carpeta o URL de origen, copia a un temporal y renombra) y después ejecuta `~/.local/bin/crewdeck core update --from <origen>/core/<so>/`, que instala el paquete de Mole igual que cualquier actualización posterior (sección 12): árbol en `~/.local/share/crewdeck/mole-<ver>/`, enlaces `current` y `previous`, **sin** enlazar `mo` en el `PATH` y sin sudo. El desempaquetado, el SHA256 por fichero y la prueba de humo los hace `crewdeck`, no el shell. Alias `crd` opcional (U-05): el instalador lo ofrece con `--alias` o preguntando si hay TTY; no lo crea si `crd` ya resuelve en el `PATH` o si `~/.local/bin/crd` existe y no es su enlace; `--uninstall` lo quita solo si apunta a `crewdeck`, y borra `~/.local/share/crewdeck/` entero. | H-20, H-21, H-22, H-36, U-05, U-07 |
| C-18 | Binario Linux de `crewdeck` estático (`*-unknown-linux-musl`) para no depender de la glibc de la distro del mini PC (D-03 abierta). TLS con `rustls` y raíces embebidas, sin OpenSSL ni certificados del sistema. | Distro sin decidir; el mini PC puede no tener `curl` ni `ca-certificates` |
| C-19 | `crewdeck --version` imprime `crewdeck <ver> (schema <N>)` y en otra línea `Mole <mole.version> (<commit7>), paquete <ver>, <os>-<arch>` leído del `manifest` de `current`; sin paquete, `Mole: no instalado (crewdeck core update)`. Sin red. | U-08 (sustituye la alternativa de D-14 de la v3) |
| C-20 | Resolución de `mo` en R5: `CREWDECK_MOLE` > `mole_path` de la config > `<datos>/current/mo` > error 5. `<datos>` = `$XDG_DATA_HOME/crewdeck` o `~/.local/share/crewdeck`, igual en macOS. | U-07 |

## 3. Decisiones

### 3.1 Del borrador, vigentes

T-01 a T-12 del borrador siguen, con estos cambios:
- **T-02** queda sustituida por U-01: un backend, dos binarios de Mole.
- **T-03**: contrato propio; el mapeo vive en `core/src/backend/mole_map/` sin `cfg` y se prueba en Docker con las muestras de los dos SO.
- **T-04** (modo humano = `exec` de `mo` con TTY) se aplica **también en Linux** (U-04).
- **T-06** queda sustituida por P-08 a P-10. Por SSH: `ssh host crewdeck status --json` funciona sin TTY; para la TUI, `ssh -t host crewdeck clean`. Ninguna de las dos es requisito de aceptación.

### 3.2 Tomadas en este plan (reversibles)

| Id | Decisión | Motivo |
|---|---|---|
| P-01 | macOS fijado en el tag `V1.75.0` (`9c8d45cfa256`); Linux en el tag `V0.8.0-linux` (`ad94984393f3`), no en la punta de la rama. | Releases publicadas (H-27). |
| P-02 (v2) | **Sin submódulos.** `vendor/mole.lock` (TOML) fija `upstream`, `ref` y `commit` por SO; las diferencias propias son parches `git format-patch` en `vendor/patches/macos/` y `vendor/patches/linux/`. `scripts/build-mole.sh <macos\|linux>` clona el commit, comprueba el hash, aplica los parches con `git am` y compila. Clones de trabajo locales para redactar parches: `~/Developer/Mole` (macOS) y `~/Developer/Mole-linux` (Linux), en ramas locales `crewdeck`. | Funciona sin commits en el repo de Crewdeck (A-04) y sin fork en GitHub (A-05). El rebase es volver a aplicar una serie corta de parches. Dos clones independientes evitan que R1 y R2 compitan por el mismo `.git`. Descargar la release oficial no vale porque lleva el parche de sudo. |
| P-03 | `analyze` sin ruta analiza `$HOME` en los dos SO. | Igual que v1. |
| P-04 | Timeouts de `mo` como constantes en `backend/mole.rs`: 30 s `status`, 600 s `analyze`, 600 s `clean`/`optimize`, 120 s `uninstall --list`. | YAGNI. |
| P-05 | `kind` de fichero: `classify(name, is_dir, head)` como en v1. | Igual. |
| P-06 | Sin A-04, se trabaja en el árbol sin ramas y con rutas disjuntas (sección 8). | Igual. |
| P-07 | Sin A-03, R1 y R2 entregan como adjuntos de su tarjeta y R4 los copia al repo. | Igual. |
| P-08 | **Bloqueo de sudo en dos capas, siempre activo** en toda ejecución de `mo` lanzada por `crewdeck` (modo humano incluido): (a) `PATH` con `~/.local/share/crewdeck/libexec/nosudo/` delante, donde `sudo` es un script que escribe `crewdeck: sudo bloqueado` en stderr y sale con 1; (b) `MOLE_NO_SUDO=1`, que el parche `vendor/patches/linux/0001-no-sudo.patch` respeta: `mole_sudo_ready` devuelve 1 sin sondear y `prompt_for_system_clean` no pregunta. En macOS solo (a) mientras R1 no recomiende un parche equivalente. | H-13 y H-25: sin bloqueo, una sesión sudo abierta o NOPASSWD haría escalar a Mole en silencio. (a) es común, sin diff y ya tiene precedente (H-26). (b) evita en la TUI de Linux el diálogo «needs sudo, Enter continue» que acabaría en «Authentication failed». |
| P-09 | Pasos que requieren root: **se omiten y se informan**, nunca se escala. `clean`: los tres pasos de sistema salen como `skipped`/`needs_privileges`; en la vista previa con su tamaño medido (C-16). `software --apply` de paquetes del sistema: `skipped`/`needs_privileges` (C-08). El texto humano lo da Mole («skipped without sudo», «Needs admin access, not removed»). | Es lo que pide el usuario. Además el reporte con tamaño le dice qué ganaría si lo hace él a mano, sin que Crewdeck tenga que pedir nada. |
| P-10 | `crewdeck` sale con error si `geteuid() == 0`, antes de lanzar `mo`, con un error del contrato (nombre propuesto `run_as_root`, código de uso; R4 lo fija en `contracts/v1.md`). | Coherente con H-11; mejor mensaje que el de Mole y válido también en la app. |
| P-11 | Actualizaciones de paquetes en Linux (`apt list --upgradable` y similares) fuera de v1. | Mole no lo hace y U-01 descarta un backend propio. Si el usuario lo quiere, sería un parche en el fork, no código Rust. |
| P-12 | Lista negra de `clean` (H-23) y no pasar `--gpu-shaders` son los mecanismos por defecto del recorte (nivel 0, sección 7). | Sin diff. |
| P-13 (v4, desarrollo) | **Mole se actualiza en el Mac solo con `scripts/update-mole.sh`, nunca con `mo update`.** `check` solo lee. `linux`/`macos [<ref>]` prepara un candidato completo en `target/update-mole/<so>-<ref7>/` (lock nuevo, parches reaplicados y regenerados, archivos compilados, **paquete candidato por arquitectura con su `manifest` en `dist/core/<so>/`** vía `build-mole.sh --package`, muestras en `contracts/samples/candidates/…`, diff de esquema, lista de vigilancia, tests, prueba de no escalada e informe) sin tocar `vendor/`, las muestras vigentes ni el código. `accept <so> <ref>` copia lock y parches a `vendor/` y solo se ejecuta con la confirmación explícita del usuario. Automático: resolver la versión, compilar, empaquetar, regenerar muestras, comparar, probar e informar. Humano: resolver conflictos de parches, decidir si se acepta, promover muestras, ajustar el mapeo, subir `schema_version`, firmar (D-17), publicar (A-05, A-06, A-09) y hacer commit (A-04). Detalle en la sección 10. | El Mole de Crewdeck va parcheado (P-08 b, P-18 y el recorte que se marque); `mo update` lo cambiaría por el oficial y perdería el bloqueo de sudo (H-22 en Linux; en macOS lo evita P-18, H-36). Separar «preparar» de «aceptar» cumple «no sustituir nada sin confirmación». Reutiliza `build-mole.sh` (R8) y los tests de mapeo (R5). |
| P-14 (nueva, ejecución) | **Mole se instala y actualiza en cada máquina solo con `crewdeck core update`** a partir de un paquete ya compilado (sección 12): obtener, verificar (firma si la hay, SHA256 de cada pieza, compatibilidad), desempaquetar aparte, verificar cada fichero, prueba de humo (`--version`, `status --json` y `analyze --json` validados por el mapeo, sudo bloqueado), y solo entonces cambio atómico de `current`; si algo falla, no cambia nada. Se conserva siempre la versión anterior en `previous` para `core rollback`. Nunca sudo, nunca compila, nunca usa `mo update` ni la release oficial. | U-07. Mismo código para la primera instalación (`install.sh`) y para las siguientes. |
| P-15 (nueva) | **Formato de paquete y `manifest`** de la sección 12.2 y 12.3, con `format: 1`. Lo produce `scripts/build-mole.sh --package` (R8) y lo consume `core/src/pkg/` (R21); R4 lo copia a `contracts/core-package.md`. Cambiarlo exige subir `format` y actualizar los dos lados. | Contrato entre productor y consumidor congelado antes de repartir. |
| P-16 (nueva) | **`crewdeck doctor`**: lista fija de comprobaciones (12.9) que reutiliza funciones de `pkg` (manifest, árbol, compatibilidad, origen) y del backend (resolución de `mo`, entorno P-08, mapeo de `status`). Sin red salvo `--online`. Códigos 0 (todo bien), 8 (avisos), 9 (algún error). | U-08. |
| P-17 (nueva) | **Origen de paquetes**: `--from` > `core_source` en `config.toml` > origen por defecto compilado (`github:<dueño>/crewdeck`, vacío hasta A-05). Formas admitidas: carpeta, `file://`, `https://`, `http://` solo hacia `localhost`/`127.0.0.1`/`[::1]`, y `github:<dueño>/<repo>`. Token de GitHub opcional, solo desde `CREWDECK_GITHUB_TOKEN` o `~/.config/crewdeck/github-token` (600); Crewdeck no guarda ni pide contraseñas ni tokens (12.4, 12.5). | U-09, H-38. |
| P-18 (nueva, la confirma R1) | **Guarda contra `mo update` en macOS**: `vendor/patches/macos/0001-no-self-update.patch`, primeras líneas de `update_mole` (`lib/manage/update.sh`): si existe `.crewdeck-manifest.json` en la raíz del árbol, `log_error "Managed by Crewdeck: use crewdeck core update"` y `exit 1`, antes de cualquier red o escritura. Opcionalmente la misma condición en `check_for_updates` (sin consultas de red desde el árbol de Crewdeck). En Linux no hace falta (H-22), pero `doctor` comprueba la guarda en los dos SO. | H-36: sin ella, `mo update` lanzado a mano desde `current` sustituiría el Mole parcheado. Es una protección como P-08 b, no un recorte (D-12); si R1 encuentra que no aplica, lo dice con datos y se decide. |
| P-19 (U1, 04-12-2026) | **`crewdeck core update` en macOS apunta por defecto a las releases oficiales de `tw93/Mole` y parchea en el cliente.** Baja la última release (código y `binaries-darwin-<arch>.tar.gz`), comprueba el SHA256 de los binarios contra el `SHA256SUMS` de la release, ancla el zip al commit probado, aplica la serie `patches/macos/` (embebida en el binario, con orden y metadatos en `series.json`) con `patch` y fuzz máximo 1, arma el árbol, lo prueba (la prueba de humo de 12.8 más `mo clean --dry-run --json` con `HOME` de scratch) e instala atómicamente conservando `previous`. Si un parche no aplica o la prueba falla, no se instala nada y se sigue con la versión parcheada anterior (`scripts/update-mole.sh patches [<tag>]` reproduce el conflicto). **Nunca se instala un Mole oficial sin parchear**, ni en `core update` ni en la primera instalación. Versión `1.75.0+cd1` (`-cd1` en nombres de directorio). El paquete propio firmado sigue siendo el origen alternativo (`--from`/`core_source`); Linux no cambia. Detalle en 12.11. | El usuario pidió actualizar desde las releases oficiales; el contrato v1 depende de los parches (emisor `--json`, guarda de `mo update`), así que se parchean en el cliente en vez de publicar un binario propio. Con V1.75.0 el árbol sale idéntico al paquete propio salvo los binarios Go, que son los oficiales. |

### 3.3 Pendientes

D-01 queda **cerrada** por U-05 (Crewdeck), D-14 por U-08 y D-15 por U-09. D-02 y D-04 a D-09 del borrador siguen igual. D-10 y D-11 de la v1 quedan **cerradas** (U-01, C-14/P-11).

| Id | Pregunta | Propuesta por defecto | Bloquea |
|---|---|---|---|
| D-03 (borrador, se precisa) | Distro y arquitectura del mini PC. | Matriz de pruebas: `debian:bookworm` arm64 nativo (apt) y `archlinux` x86_64 emulado (pacman, la plataforma principal de Mole Linux). Si gana otra distro, solo funciona la parte de usuario (README de `linux`). | R9 (matriz final) y la matriz de muestras de R20 |
| D-05 (sigue) | `clean` y `optimize` sin JSON en ningún SO. ¿Parche en el fork o parseo de texto? | Hecho nuevo a favor del parche en Linux: toda la salida de `clean` pasa por `report_line`, `skip_line`, `review_line` y `group_flush` (`bin/clean.sh:51-195`), y la de `optimize` por `opt_line`/`opt_warn`/`opt_hint`/`opt_outcome` (`lib/optimize/tasks.sh:25-44`). Un emisor de eventos en esas funciones sería un parche corto. R1 (macOS) y R2 (Linux) estiman coste con ficheros y líneas; el usuario decide antes de R5. | `--json` de `clean`/`optimize` en R5 |
| D-12 (nueva) | Tabla de recorte de la sección 7. | Ninguna marca = conservar todo. Recomendación: niveles 0 y 1 solamente. | R8 (parte de recorte) |
| D-13 (nueva) | En modo humano, ¿se permite a Mole pedir sudo en su propia TUI? | **No**: P-08 también en modo humano. Quien quiera el paso de sistema puede ejecutar el comando que Mole ya le muestra. | Nada (si dice que sí, se quita P-08 en modo humano) |
| D-14 (cerrada por U-08) | ¿Comando `crewdeck doctor`? | **Entra en la v1** (P-16, 12.9, R21). La v3 lo dejaba fuera porque el usuario no podía actualizar Mole por su cuenta; con `crewdeck core` (U-07) sí puede, y el aviso de versión nueva tiene sentido. La red solo con `--online`. | n/a |
| D-15 (resuelta por U-09) | Origen por defecto de los paquetes. | Releases de GitHub del repo `crewdeck` (opción B). Existe solo cuando A-05, A-06 y A-09 estén concedidas y haya una release publicada; antes, `--from` y `core_source`. | n/a |
| D-16 (nueva) | ¿Repo `crewdeck` público o privado? Si es privado, ¿cómo se autentica el mini PC? | **Público.** No hay nada secreto en el código ni en los paquetes, el mini PC no guarda ningún token, `install.sh` puede descargar sin credenciales y cumplir la GPL (fuente junto al binario) es trivial. Si el usuario lo quiere privado: token de grano fino con «Contents: read» solo sobre ese repo y caducidad de un año como mucho, en `CREWDECK_GITHUB_TOKEN` o en `~/.config/crewdeck/github-token` (permisos 600, `crewdeck` se niega a leerlo si son más abiertos); `install.sh` no descarga de un repo privado y hay que usar `--from` con una carpeta copiada (12.5). | Nada del reparto: R21 implementa los dos caminos. Decide qué se publica y cómo se instala el mini PC. |
| D-17 (nueva) | ¿Se firma el `SHA256SUMS` de cada release con minisign? | **Sí.** El SHA256 sale del mismo sitio que el paquete: si alguien publica una release con la cuenta o un token robados, sube también el `SHA256SUMS` que cuadra. Una firma con una clave que solo está en el Mac y con contraseña sí lo detecta. Coste bajo: verificación con el crate `minisign-verify` (sin dependencias en el mini PC), clave pública embebida en `crewdeck`, firma en un contenedor Debian que pide la contraseña al usuario. Contra: hay que guardar copia de la clave secreta; si se pierde, se genera otra y se publica un `crewdeck` nuevo. Las atestaciones de releases inmutables (H-39) se descartan como verificación (necesitan `gh` en el mini PC y no protegen de una release nueva), pero se recomienda activar las releases inmutables en el repo (12.6). | Nada del reparto: R8 y R21 implementan la firma con claves de prueba. Decide si la build de release embebe una clave pública (y entonces la firma es obligatoria). |

## Interfaz y gráficos (PENDIENTE, la rellena el usuario)

Igual que en el borrador. **La fase C y las tarjetas R10, R12 y R14 siguen bloqueadas** hasta que esta sección esté completa, Xcode instalado (A-02) y D-05, D-06, D-08 y D-09 cerradas (D-01 ya lo está: la app es `Crewdeck.app`; el identificador de bundle lo fija R10). Aplica solo a la app de macOS: Linux no tiene GUI (U-04).

---

## 4. Entorno

| Campo | Valor |
|---|---|
| Repo del proyecto | `/Users/user/Developer/crewdeck` (nombre cerrado, U-05). **No existe** (comprobado 30-11): lo crea R4 con A-03. Hasta entonces no hay raíz Git ni rama base fijables. |
| Rama base | `main`, creada con `git init -b main` en R4. Sin commits (A-04) no hay rama de trabajo útil (P-06). |
| Ramas de trabajo | Con A-04: `<type>/<topic>` por tarjeta en `git worktree`. Sin A-04: ninguna. |
| Ramas protegidas | `main` del repo: solo con aprobación (A-07). En los clones de Mole, los tags `V1.75.0` y `V0.8.0-linux` no se mueven; los parches van en ramas locales `crewdeck`. |
| Mole macOS | Clon de trabajo `~/Developer/Mole` (no existe; lo crea R1) desde `V1.75.0`. |
| Mole Linux | Clon de trabajo `~/Developer/Mole-linux` (no existe; lo crea R2) desde `V0.8.0-linux`. |
| Versiones de Mole | Tags por SO con expresión exacta (H-28): macOS `^V[0-9]+\.[0-9]+\.[0-9]+$` en `main`, Linux `^V[0-9]+\.[0-9]+\.[0-9]+-linux$` en `linux`; los `-windows` se ignoran. Fijadas en `vendor/mole.lock`; solo cambian con `update-mole.sh accept` (P-13). |
| Candidatos de actualización | `target/update-mole/<so>-<ref7>/` (ignorado por Git al estar bajo `target/`), con el paquete candidato en `dist/core/<so>/`, y muestras en `contracts/samples/candidates/<so>-<versión>+<commit7>/`. |
| Paquetes de Mole | Producidos por `scripts/build-mole.sh <so> --package [--sign <clave>] --out <dir>` en `<dir>/core/<so>/` (formato en 12.2). `dist/` del repo = carpeta de instalación completa: `crewdeck-<ver>-<os>-<arch>.tar.gz` + `SHA256SUMS` + `core/linux/` + `core/macos/`. |
| Origen de paquetes (P-17) | `--from` > `core_source` en `config.toml` > `github:<dueño>/crewdeck` compilado (vacío hasta A-05; D-15). Token opcional (D-16): `CREWDECK_GITHUB_TOKEN` o `~/.config/crewdeck/github-token` (600). |
| Firma (D-17) | Clave pública en `keys/crewdeck-core.pub` (solo si el usuario la genera); clave secreta en el Mac, fuera del repo: `~/.config/crewdeck-release/minisign.key` (600, con contraseña). Tests: claves de prueba desechables en `core/tests/fixtures/pkg/` y en el scratch de cada tarjeta. |
| Config y datos de Crewdeck | `~/.config/crewdeck/config.toml` (`core_source`, `mole_path`, `profile`). Datos en `<datos>` = `$XDG_DATA_HOME/crewdeck` o `~/.local/share/crewdeck/` en los dos SO: `mole-<ver>/` (árboles instalados, cada uno con `.crewdeck-manifest.json`), `current` y `previous` (enlaces simbólicos relativos), `.staging/`, `.core.lock`, `libexec/nosudo/sudo`. Variable de entorno para la ruta de `mo`: `CREWDECK_MOLE`. |
| Host | macOS 26.6.2 `arm64`; Docker server `linux/arm64` (comprobado 30-11). |
| Linux de pruebas | `debian:bookworm` arm64 nativo; `archlinux:latest` con `--platform linux/amd64` (emulado). Siempre con un usuario no root `u`. |
| Herramientas en el Mac | Docker, git, brew, jq, swift (CLT), python3. Rust no (A-01). Go no hace falta. Xcode completo no (A-02, solo fase C). |
| Instalación resultante (Linux y macOS) | `~/.local/bin/crewdeck` (en Linux musl estático) + `~/.local/share/crewdeck/mole-<ver>/` (árbol del paquete, sin `mo` en el `PATH`) + `current` → `mole-<ver>` + `previous` (tras la primera actualización) + `~/.local/share/crewdeck/libexec/nosudo/sudo` + opcional `~/.local/bin/crd` (enlace a `crewdeck`, solo si el usuario lo pide). En la máquina de destino no hace falta Go, Docker ni `minisign`; `curl` o `wget` solo si `install.sh` descarga de una URL (con `--from <carpeta>` no). Dependencias de Mole en la máquina: bash y utilidades GNU (R2 da la lista exacta; `doctor` la comprueba). Comparte con un Mole oficial `~/.config/mole/` y `~/.local/state/mole/operations.log`. |
| Espacio Kanban | Con A-03, `workspace_kind="dir"` y `workspace_path="/Users/user/Developer/crewdeck"`. R1 y R2 pueden ir en `scratch` (P-07). |

**Comandos de verificación reutilizados** (desde la raíz del repo):

```bash
# Tests del workspace (arm64 nativo)
docker run --rm -v "$PWD":/src -w /src -v crewdeck-cargo:/usr/local/cargo/registry \
  -e CARGO_TARGET_DIR=/src/target/linux rust:1-bookworm cargo test --workspace

# Comprobación de tipos para macOS sin Rust en el Mac
docker run --rm -v "$PWD":/src -w /src -v crewdeck-cargo:/usr/local/cargo/registry \
  -e CARGO_TARGET_DIR=/src/target/darwin-check rust:1-bookworm \
  sh -c 'rustup target add aarch64-apple-darwin && cargo check --workspace --target aarch64-apple-darwin'

# Binario Linux estático (arm64; x86_64 igual con --platform linux/amd64 y su target)
docker run --rm -v "$PWD":/src -w /src -v crewdeck-cargo:/usr/local/cargo/registry \
  -e CARGO_TARGET_DIR=/src/target/musl rust:1-bookworm \
  sh -c 'rustup target add aarch64-unknown-linux-musl && cargo build --release -p crewdeck-cli --target aarch64-unknown-linux-musl'

# Mole Linux recortado (archivos + SHA256SUMS en dist/mole-linux/)
scripts/build-mole.sh linux   # internamente: imagen Go del go.mod (hoy go1.26.10) + scripts/build-release.sh del fork

# Actualización de Mole (P-13, sección 10): solo lectura / candidato sin tocar vendor/
scripts/update-mole.sh check
scripts/update-mole.sh linux linux --quick   # punta de la rama, solo Debian arm64

# Prueba como usuario no root, sin TTY, con sudo NOPASSWD disponible (para probar que no escala)
docker run --rm -v "$PWD/dist":/dist debian:bookworm bash -c '
  apt-get update -qq && apt-get install -y -qq sudo jq procps >/dev/null
  useradd -m u && echo "u ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/u
  mv /usr/bin/sudo /usr/bin/sudo.real
  printf "#!/bin/sh\necho \"\$@\" >> /tmp/sudo.calls\nexec /usr/bin/sudo.real \"\$@\"\n" > /usr/bin/sudo && chmod 755 /usr/bin/sudo
  su - u -c "/dist/install.sh --profile cli --from /dist </dev/null"
  su - u -c "crewdeck status --json </dev/null | jq -e .schema_version"
  su - u -c "crewdeck analyze --json </dev/null | jq -e .data.total_bytes"
  su - u -c "crewdeck clean --json </dev/null | jq .data"
  test ! -s /tmp/sudo.calls && echo "OK: ninguna llamada a sudo"'
```

(Los nombres `--from`, `.data.total_bytes` y `--profile` son los del borrador y de R4/R8; si R4 los cambia en `contracts/v1.md`, manda el contrato.)

**Pruebas de `crewdeck core` sin remoto** (R21 y R9; detalle en 12.10). Servidor local de ficheros dentro del mismo contenedor de destino, en `127.0.0.1`, sin GitHub ni A-05/A-06/A-09 y sin excepciones en el código:

```bash
docker run --rm -v "$PWD":/src:ro -v "$PWD/dist":/dist:ro -v "$PWD/target/ghmock":/ghmock:ro debian:bookworm bash -c '
  apt-get update -qq && apt-get install -y -qq sudo jq procps python3 >/dev/null
  …usuario u con NOPASSWD y registrador de sudo, como en el bloque anterior…
  # Origen HTTP con los paquetes de build-mole.sh --package; GitHub simulado (12.10: JSON de releases, 302 a otra máquina, registro de cabeceras)
  (cd /dist && python3 -m http.server 8000 --bind 127.0.0.1 >/dev/null 2>&1 &)
  (python3 /src/tests/docker/core/ghmock.py --root /ghmock --port 8001 --redirect-to http://localhost:8000 >/tmp/ghmock.log 2>&1 &)
  su - u -c "/dist/install.sh --from /dist </dev/null"                       # carpeta
  su - u -c "crewdeck core status --json --from http://127.0.0.1:8000/core/linux/ | jq -e .data.installed.version"
  su - u -c "CREWDECK_GITHUB_API=http://127.0.0.1:8001 crewdeck core status --json --from github:prueba/crewdeck"
  su - u -c "crewdeck doctor --json; echo exit=\$?"
  test ! -s /tmp/sudo.calls && echo "OK: ninguna llamada a sudo"'
```

`http://` solo se acepta hacia `localhost`, `127.0.0.1` o `[::1]` (P-17). `CREWDECK_GITHUB_API` cambia la base de la API de GitHub (por defecto `https://api.github.com`) y sigue esa misma regla; sirve para probar el camino de GitHub, el token y las redirecciones (`127.0.0.1` y `localhost` cuentan como máquinas distintas) sin red.

## 5. Autorizaciones

> Copia literal de lo que el usuario ha permitido (borrador, sección 5):
> «se lo voy a pasar a organizador personal para que desde ahí lo ejecute y con el tablero Kanban vaya implementando todo»
>
> De la tarjeta t_e9d445cd: «Instalar toolchains, crear el fork en GitHub, commits, push, merge y `--apply` real en su Mac NO están autorizados» · «Pruebas destructivas solo en Docker (hay Docker en el Mac)» · «muestras reales de `mo` (solo --dry-run o lectura)».
>
> De la tarjeta t_179c9aed: «Sudo no es un requisito del usuario» · «Es un fork propio (GPL-3.0): podemos recortar» · «NO recortes por tu cuenta en el plan» · «Sigue pendiente del usuario: la sección "Interfaz y gráficos" (fase de app bloqueada) y las autorizaciones A-01…A-08. No las marques.»
>
> De la tarjeta t_4f90d923: «El alias no se instala por defecto: el instalador lo ofrece como opción (symlink `~/.local/bin/crd`) y `--uninstall` lo quita» · «imprime informe (versión anterior y nueva, parches aplicados, cambios de esquema, tests) sin hacer commit ni sustituir nada hasta confirmación explícita del usuario» · «ajustar el mapeo y subir `schema_version` es decisión humana; el script solo avisa» · «En macOS, solo la parte que no necesite Rust en el Mac (A-01 sigue sin concederse)» · «El usuario todavía NO ha respondido a: A-01…A-08, D-03, D-05, D-12 y D-13. Déjalas todas abiertas y sin marcar» · «No lo des por bueno: recomprueba en R4 antes de reservar nada».
>
> De la tarjeta t_2c4dfb8c: «Nunca sudo. Nunca compilar en la máquina de destino (el mini PC no necesita Go ni Docker)» · «Origen por defecto (D-15, decidido por el usuario): releases de GitHub del repo de Crewdeck (opción B)» · «Necesita repo remoto, push y publicar releases: depende de A-05/A-06 (sin conceder)» · «Crewdeck no guarda ni pide contraseñas» · «Pruebas en Docker obligatorias en la aceptación […] todo como usuario no root, sin sudo. macOS: lo que no necesite Rust en el Mac (A-01 sigue sin concederse)» · «A-01…A-08, D-03, D-05, D-12, D-13 y la sección «Interfaz y gráficos» siguen pendientes del usuario. No los des por concedidos» · «R4 sigue sin poder arrancar sin A-03» · «No crees tarjetas».

**Cubierto por el encargo (no requiere marcar nada):**
- Ejecutar el plan por Kanban.
- Docker efímero y descarga de imágenes (`rust:1-bookworm`, `golang:1.26`, `debian:bookworm`, `archlinux:latest`, `python:3-slim`) y de dependencias **dentro** de los contenedores.
- Clones locales de Mole en `~/Developer/Mole` y `~/Developer/Mole-linux`, con ramas locales y commits **solo en esos clones** para generar los parches (el borrador da el clon local como alternativa sin autorización). Si el usuario entiende que esos commits locales también caen bajo A-04, R1 y R2 generan los parches con `git diff` sin commit.
- Ejecutar `mo` en el Mac **solo** con `--dry-run`, `--json` de lectura o `--list`, con `MO_NO_OPLOG=1`.
- `swift` de Command Line Tools para `uti_dump.swift` (solo lectura).
- `scripts/update-mole.sh check`, `linux` y `macos` (R20 y después): lecturas de red (`git ls-remote`, clones parciales), Docker efímero y escritura **solo** en `target/update-mole/**` y en carpetas nuevas de `contracts/samples/candidates/**`. En macOS, `mo` solo con lo permitido arriba.
- `scripts/update-mole.sh accept` sobre el repo real: **solo** con la confirmación explícita del usuario en la tarjeta o en el chat; R20 lo prueba únicamente en una copia del repo en su scratch. Nunca hace commit.
- `crewdeck core update|rollback|status`, `doctor` e `install.sh` (R21, R9): **solo dentro de contenedores Docker efímeros**, como usuario no root, con orígenes locales (carpeta o `python3 -m http.server` en `127.0.0.1`). Ninguna tarjeta los ejecuta contra `~/.local/share/crewdeck` del Mac (además no hay binario macOS sin A-01) ni contra GitHub real.
- Claves minisign **de prueba** (sin contraseña, desechables) generadas en contenedores o en el scratch de la tarjeta, para R8 y R21. Nunca se generan ni se usan claves reales: la clave de release la crea y la usa el usuario (D-17).
- En el Mac, para la parte macOS sin Rust (R8): desempaquetar el paquete macOS en el scratch de la tarjeta, comprobar sus SHA256 y ejecutar ese `mo` **solo** con `--version`, `status --json` y `analyze --json <carpeta de prueba>`, con `MO_NO_OPLOG=1` y el `sudo` falso de P-08 delante en el `PATH`.

**Respuestas del usuario (30-11, tras la v4), literales:**
> A-03: «Sí, autorizado» · A-04: «Sí, commits locales» (sin push) · A-01: «Sí, instalar Rust» (rustup, nivel usuario).
> D-05: «Parche con emisor JSON en el fork» (cerrada: `clean` y `optimize` `--json` por parche en el fork, no por parseo de texto).
> D-13: «No, sudo bloqueado también en modo humano» (cerrada: P-08 también en modo humano).
> Sin responder y abiertas: A-02, A-05, A-06, A-07, A-08, A-09, D-03, D-12, D-16, D-17 y la sección «Interfaz y gráficos». Sin D-12 el recorte de R8 no se hace.

**Pendientes (el usuario marca; ninguna tarjeta las da por concedidas):**
- [x] **A-01 (concedida 30-11)** Instalar Rust en el Mac (`rustup`, nivel usuario). Sin ella, la parte macOS de R5, R8, R9, R20 y R21 que ejecuta `crewdeck` en el Mac y toda R17 quedan pendientes.
- [ ] **A-02** Instalar Xcode completo. Solo fase C.
- [x] **A-03 (concedida 30-11)** Crear `/Users/user/Developer/crewdeck` con `git init -b main` y escribir en él (sin commits). La necesita R4 y lo posterior, R20 y R21 incluidas.
- [x] **A-04 (concedida 30-11)** Commits locales semánticos en el repo de Crewdeck, uno por tarjeta.
- [ ] **A-05** (texto ajustado en v4) Crear el repo `crewdeck` en GitHub, con la visibilidad que se elija en D-16. El fork `tw93/Mole` sigue sin hacer falta (P-02). Sin A-05 no hay origen por defecto (D-15).
- [ ] **A-06** Push a remoto.
- [ ] **A-07** Fusionar a `main`.
- [ ] **A-08** `--apply` real en el Mac del usuario.
- [ ] **A-09** (nueva) Publicar releases en el repo `crewdeck` (crear la release `core-<so>-<ver>`, subir paquetes, `manifest`, fuente, `SHA256SUMS` y, con D-17, su firma). Lo hace el usuario siguiendo `docs/update-mole.md`; ninguna tarjeta publica.

---

## 6. Fases

Bloques de reparto: **A** (se reparte ya), **B** (se detalla al cerrar A), **C** (bloqueada). Cada tarjeta cierra con una verificación consolidada.

### Fase A: reconocimiento, parche sin sudo, contrato y esqueleto

**A.1 Mole macOS (R1).** Como v1 A.1 (clon en `V1.75.0`, binarios Go en Docker o de la release con `SHA256SUMS`, reubicación, muestras macOS con `MO_NO_OPLOG=1` con y sin TTY, informe `docs/recon/mole-macos.md`), más:
- Auditoría de sudo en `main`: cada llamada (fichero:línea), si es sonda o uso real, si usa ruta absoluta, y qué hace Mole cuando `sudo` falla. Ejecutar `clean`, `optimize`, `installer` y `uninstall` con `--dry-run` **con** el `sudo` falso de P-08 delante en el `PATH` y comparar con la ejecución sin él. Recomendar si hace falta un parche `MOLE_NO_SUDO` en `main` (y de qué tamaño) o basta el `PATH`.
- Confirmar campos de `status --json` en macOS frente a H-15 (`peripherals`, `top_apps`, `restart_reason`, `hardware`) y los de `uninstall --list` (C-14: ¿`size` texto o número?).
- Comprobar si el `install.sh` de `main` con `--prefix` enlaza `mo` en el `PATH` (solo como dato; C-05 retirada).
- D-05 parte macOS: dónde añadir eventos JSON a `clean`, `optimize`, `installer` y `uninstall`, ficheros:línea y coste.
- **P-18 (H-36):** leer `update_mole`, `resolve_mole_source_path` y `check_for_updates` (`lib/manage/update.sh`) y la entrada `update` de `mole`; confirmar que `mo update` lanzado desde un árbol reubicado lo sobrescribiría; redactar `vendor/patches/macos/0001-no-self-update.patch` (guarda por `.crewdeck-manifest.json` en la raíz del árbol, antes de red o escritura) y probarlo **sin ejecutar `mo update` en el Mac**: en Docker `debian:bookworm`, `bash -c 'source lib/manage/update.sh …; update_mole'` con `curl` y `sudo` sustituidos por registradores, con y sin el fichero marcador; con marcador sale con 1 y los registradores quedan vacíos. Si no hace falta o no es viable, explicarlo con ficheros:línea.
- Árbol mínimo del paquete macOS (H-37): qué ficheros necesita `mo` para `status`, `analyze`, `clean --dry-run` y `uninstall --list` tras la reubicación (`mole`, `mo`, `bin/`, `lib/` y los dos binarios Go, o más).

**A.2 Mole Linux (R2).** Todo en Docker, siempre como usuario no root:
- Clon `~/Developer/Mole-linux` en `V0.8.0-linux`, rama local `crewdeck`. Compilar con `scripts/build-release.sh` del propio Mole en `golang:1.26` (arm64 y x86_64).
- Muestras en `contracts/samples/linux/{debian-arm64,arch-amd64}/` (stdout, stderr y código de salida por separado, `MO_NO_OPLOG=1`, `timeout 300`): `status --json`, `analyze --json ~`, `analyze --json`, `history --json`, `uninstall --list` (con Flatpak de usuario y un paquete apt/pacman instalados para que salgan las dos clases), `clean --dry-run`, `optimize --dry-run`, `uninstall --dry-run <app>`, `purge --dry-run`. Cada una sin TTY (`</dev/null`) y con TTY (`script -qec '…' /dev/null`).
- Parche `0001-no-sudo.patch` (P-08 b): dos guardas, en `mole_sudo_ready` (`lib/core/common.sh`) y en `prompt_for_system_clean` (`bin/clean.sh`), más casos en `tests/clean.bats` y `tests/uninstall.bats`. Prueba: contenedor con sudo NOPASSWD y el registrador de llamadas de la sección 4; con `MOLE_NO_SUDO=1`, `mo clean` real y `mo uninstall --yes <paquete apt>` dejan `/tmp/sudo.calls` vacío y muestran «skipped without sudo» / «Needs admin access». Sin la variable, el mismo contenedor sí registra llamadas (prueba de que el parche es lo que bloquea).
- Inventario para la tabla de la sección 7: qué filas aparecen de verdad en `clean --dry-run` y `optimize --dry-run` en un Debian/Arch sin escritorio (confirma o corrige H-24).
- Lista exacta de etiquetas privilegiadas de C-16 y de dependencias de Mole en la máquina (paquetes mínimos para que corran `clean`, `optimize`, `status`, `analyze`).
- D-05 parte Linux: coste de un emisor de eventos en las funciones de H-24/D-05 (ficheros:línea), frente a parsear el texto con `NO_COLOR=1`.
- Informe `docs/recon/mole-linux.md`.

**A.3 Contrato y esqueleto (R4).** Como v1 A.3, con estos cambios:
- `contracts/v1.md`: cada campo con su origen en **las dos** muestras (`macos/` y `linux/`) o `null` justificado; C-03 (v2), C-08 (v2), C-13, C-14, C-16; P-10 (`run_as_root`); `software` = apps en los dos SO. **Además (v4):** `core status`, `core update`, `core rollback` y `doctor` con sus envoltorios `--json` y errores de 12.8 y 12.9; códigos **6 a 9 reservados** para ellos (ningún otro subcomando los usa); `--version` según C-19.
- `contracts/core-package.md`: copia literal de 12.2, 12.3 y 12.4 de este plan (formato de paquete, `manifest`, `index.json`, origen). Lo consumen R8 (productor) y R21 (consumidor).
- Estructura de `core`: `error.rs`, `contract.rs` (`Envelope<T>`, `Kind`, `ItemStatus`, y la línea exacta `pub const SCHEMA_VERSION: u32 = 1;`, que `build-mole.sh --package` lee con `grep`), `config.rs` (con `core_source: Option<String>` y `mole_path: Option<PathBuf>`), `backend.rs` (trait + hook interactivo), `backend/mole.rs` (stub `unsupported_on_platform`), `backend/mole_map/{mod,status,analyze,software}.rs` (vacíos, sin `cfg`), `filetype.rs` (stubs), **`pkg/mod.rs` y `doctor.rs`** con las firmas públicas de 12.8 y 12.9 que devuelven el error `not_implemented` (código 4). **No** hay `platform/linux/**` ni dependencia `walkdir`; `libc` para `geteuid` y, más adelante, `flock`.
- `vendor/mole.lock` con los dos commits de P-01, `vendor/patches/linux/0001-no-sudo.patch` copiado de R2 y `vendor/patches/macos/0001-no-self-update.patch` de R1 si lo entregó.
- `cli/src/main.rs` completo: `status`, `analyze [PATH]`, `clean`, `software`, `optimize`, **`core status [--from <origen>] [--offline]`, `core update [--from <origen>] [--version <ver>] [--reinstall]`, `core rollback`, `doctor [--online] [--from <origen>]`**, `--json`, `--apply`, `--config`, `--version` (C-19), `filetypes coverage <ruta>` oculto, comprobación de root (P-10) antes de cualquier subcomando. Versión del workspace en `[workspace.package] version` de `Cargo.toml` (la lee `build-mole.sh` para `min_crewdeck`).
- Tests: código de salida por variante de error (incluido `run_as_root` y los de 12.8), `Status` de ejemplo igual a un fixture, error en snake_case, config por defecto y `profile` inválido, `core status --json` y `doctor --json` devuelven `not_implemented` con código 4.

**Verificación de la fase A:** existen `docs/recon/mole-macos.md`, `docs/recon/mole-linux.md`, `contracts/v1.md`, `contracts/core-package.md`, las muestras de los dos SO y el parche con su prueba de no escalada; D-05 tiene datos de los dos SO; P-18 tiene recomendación con datos; en Docker pasan `cargo test --workspace` y `cargo check --target aarch64-apple-darwin`; `crewdeck status --json` sale con el envoltorio `unsupported_on_platform` y código 4; R18 aprueba.

**Estado de la fase A: VERIFICADA (2026-12-02, Checkpoint t_2d2d776e; R1 t_a114173f, R2 t_f175e2e3, R4 t_c3e4c2e5 + R4b t_c936a6a4, R18 t_52a2612f aprobada).**
- Repo `/Users/user/Developer/crewdeck` (`main`, sin remoto, sin push): commits `11d1352` (feat: contrato v1, esqueleto Rust y parches de Mole) y `61c996a` (fix: doctor informa de config inválida, de R4b tras la revisión de R18). Árbol limpio.
- Recomputado por el Orquestador en Docker: `cargo test --workspace` (cli 10 + core 14, exit 0), `cargo check --workspace --target aarch64-apple-darwin` (exit 0); binario como usuario: `status --json` → `unsupported_on_platform` (4), `core status --json` y `doctor --json` → `not_implemented` (4); como root → `run_as_root` (2). `~/.local/share/crewdeck` no existe y `~/.local/bin` no contiene `crewdeck` ni `mo`. `diff` de `contracts/core-package.md` frente a 12.2-12.4: 2 líneas de formato.
- Clones: `~/Developer/Mole` rama `crewdeck` HEAD `1f1ed804` (tag `V1.75.0` = `9c8d45cf…` intacto); `~/Developer/Mole-linux` rama `crewdeck` HEAD `c3139645` (tag `V0.8.0-linux` = `ad949843…` intacto).
- **P-18 CONFIRMADA** (H-36): `vendor/patches/macos/0001-no-self-update.patch` probado en Docker (con marcador sale 1 sin red; control sin parche sí actúa). **Parche Linux `0001-no-sudo`** probado: `/tmp/sudo.calls` vacío con `MOLE_NO_SUDO=1` y 4-5 llamadas sin ella (Debian y Arch); bats Debian 281/281.
- **D-05 CERRADA** («parche con emisor JSON en el fork»). Coste medido: macOS `clean` ≈70-90 líneas, `optimize` ≈40-50, `installer` ≈30-40, `uninstall` ≈60-80 (total ≈230-290); Linux `clean` ≈100-130, `optimize` ≈10 tocadas con `events.sh` compartido (el texto no sirve para `optimize`: no imprime el resultado por tarea). Se implementa en la tarjeta nueva **R22** (solo `clean` y `optimize`). **D-13 CERRADA** (sudo bloqueado también en modo humano).
- **Árbol mínimo macOS (H-37):** `mole`, `mo`, `bin/`, `lib/` más `bin/analyze-go` y `bin/status-go` (60 ficheros, 11 MB); probado también recortado (47 ficheros). Se empaqueta el árbol completo.
- **Discrepancias del plan con la realidad:** (1) H-35 (nombre `crewdeck`): sin cambios (crates.io, Homebrew formula y cask 404; 40 repos de GitHub, máx. 4 estrellas; `crd` existe como crate, no afecta). (2) macOS `status --json` no tiene `peripherals`, `top_apps` ni `restart_reason` (H-15) y `hardware` trae 6 campos y puede venir vacío; trae `bluetooth[]`. (3) macOS `uninstall --list`: JSON solo sin TTY, `size` es texto («3.39GB», «--»), sin `last_used` ni `needs_sudo`. (4) **`mo uninstall --yes` no existe en macOS** y el borrado real exige terminal: `software --apply` en macOS no existe en v1 (`unsupported_on_platform`, 4). (5) Linux `uninstall --list` solo lista paquetes con `.desktop` (vacío y en texto en un servidor), sin `scope` de Flatpak; `analyze --json` sin ruta no trae `large_files`/`total_files`. (6) H-25: `MOLE_TEST_NO_AUTH` en 41 puntos y bloquea la Papelera (no sirve como bloqueo de sudo). (7) P-04: `clean --dry-run` en macOS tarda 8-9 min (600 s queda justo). (8) Con TTY `mo` consulta GitHub y escribe `~/.cache/mole`; `clean --dry-run` escribe `~/.config/mole/clean-list.txt`. (9) Envoltorio del contrato unificado `{schema_version, kind, os?, backend?, data?, error.kind}` (no el del borrador); errores `backend_failed` (1), `run_as_root` (2), `not_implemented` (4); `pkg::installed` devuelve `Ok(None)`. (10) Mole sale con 0 y salida vacía si falta un fichero de `lib/`: validar la salida, no el código.
- **Pendientes menores de R18 (asignados a R5):** frase inexacta de `contracts/v1.md` §7 («Excepción de v1»: el código 9 de `doctor` con config inválida sí está en 12.9), campos públicos de `ActionReport`/`SoftwareReport` (privatizarlos), rama `unreachable!` en `cli/src/main.rs:311` (opcional). Antes de publicar el repo (decisión del usuario, no bloquea la fase B): datos personales en muestras y parche Linux, y la licencia.
- Rust nativo **no** está instalado en el Mac (A-01 concedida): lo instala la primera tarjeta que lo necesite (R5).
- **Fase B repartida (v4.1):** se añade R22 (emisor JSON de D-05) y R5 pasa a depender de R22 y R15; ver sección 8.

### Fase B: backend único, paquetes de Mole, `crewdeck core`/`doctor`, instalador y clasificador

Se detalla al cerrar A (depende de D-05, D-12, las muestras y el contrato). Resumen:

- **R5 `MoleBackend` (macOS y Linux):** resolución de `mo` según C-20 (`CREWDECK_MOLE` > config > `<datos>/current/mo` > error 5); entorno de P-08 en toda ejecución; timeouts P-04; modo humano `exec` con TTY en los dos SO (vista previa por defecto: `crewdeck clean` → `mo clean --dry-run`; `--apply` → `mo clean`); mapeos `status`, `analyze` y `software` de las dos plataformas con tests sobre las muestras; los tests de mapeo leen la raíz de muestras de `CREWDECK_SAMPLES` (por defecto `contracts/samples`) para que R20 los pase con muestras candidatas; `clean`/`optimize` `--json` según D-05; `needs_privileges` según C-08/C-16. **Para R21 (v4), API pública sin duplicar nada:** `backend::mole::mole_command(mo: &Path, shim_dir: &Path) -> Command` (entorno P-08 con el directorio de `sudo` que se le pase), `backend::mole::status_json(mo, shim_dir) -> Result<Status>` y `analyze_json(mo, shim_dir, path) -> Result<Analyze>` (ejecutan y mapean un `mo` cualquiera, no solo `current`), y `backend::nosudo::ensure(datos) -> Result<PathBuf>` (escribe o repara `libexec/nosudo/sudo`). Verificación: tests en Docker + el bloque no root de la sección 4 con el árbol de R2. Parte macOS real solo con A-01.
- **R8 compilación, paquetes de Mole y recorte:** `scripts/build-mole.sh <macos|linux> [--lock <fichero>] [--patches <dir>] [--out <dir>] [--package] [--sign <clave>] [--build-rev <N>]` (P-02; por defecto `vendor/mole.lock`, `vendor/patches/<so>/` y `dist/`), imagen Go derivada del `toolchain` del `go.mod` del commit (`go1.26.10` → `golang:1.26.10`; si esa etiqueta no existe, `golang:1.26` con `GOTOOLCHAIN=go1.26.10`), parches con `git am --3way` y, si uno no aplica, salida 20 con `patch failed: <fichero>` y la ruta del clon. Con `--package`: produce en `<out>/core/<so>/` el paquete de cada arquitectura (Linux `aarch64` y `x86_64`; macOS `aarch64`), su `manifest`, la fuente, `index.json` y `SHA256SUMS` según 12.2 a 12.4 y 12.7; con `--sign`, `SHA256SUMS.minisig` (minisign de Debian en un contenedor). `scripts/build-linux.sh` (musl, C-18) deja `dist/crewdeck-<ver>-linux-<arch>.tar.gz` + `dist/SHA256SUMS`, y embebe `keys/crewdeck-core.pub` y el origen por defecto (`scripts/release.env`) solo si existen. Plantilla de lista negra si el usuario marca filas de nivel 0, y parches de nivel 1 de las filas marcadas en la sección 7. Si la tabla está sin marcar cuando empiece, no recorta nada y lo dice. **`install.sh` pasa a R21.**
- **R15 clasificador** (sin cambios respecto a v1, con la lectura de licencias 0.5 al principio: Linguist, shared-mime-info y UTI, veredicto con enlace por fuente).
- **R17 cobertura** (A-01).
- **R21 `crewdeck core`, `crewdeck doctor` e `install.sh` (nueva):** `core/src/pkg/` (origen, descarga, verificación, desempaquetado seguro, prueba de humo, cambio atómico, rollback, estado) y `core/src/doctor.rs` según la sección 12; `install.sh` según C-17 v4. Pruebas obligatorias en Docker de 12.10. Ficha completa en 8.3.
- **R20 actualización de Mole** (P-13): `scripts/update-mole.sh` y `docs/update-mole.md` según la sección 10; el candidato incluye el paquete (`build-mole.sh --package`). Ficha completa en 8.2.
- **R19 revisión independiente** del diff completo: CLI, parches de Mole, `build-mole.sh`, `install.sh`, `update-mole.sh` y `core/src/pkg/` + `doctor.rs`. Foco: P-08 sin huecos, vista previa por defecto, nada de `-y` añadido, ningún parche que toque reglas de seguridad de Mole, `update-mole.sh` que no escriba fuera de `target/update-mole/**` y `contracts/samples/candidates/**` salvo en `accept`, y **el camino de actualización**: nada se interpreta antes de verificar su hash (y la firma si hay clave), extracción sin rutas absolutas, `..`, enlaces ni permisos especiales, `current` solo cambia tras la prueba de humo y con `rename`, `previous` siempre utilizable, `rollback` verifica antes de cambiar, el token nunca se registra ni viaja a otra máquina, ninguna ruta del código llama a sudo ni a `mo update`.
- **R9 verificación integral** (fase 7 sin app): matriz D-03 (Debian arm64, Arch x86_64 emulado), usuario no root, sin TTY y con TTY (`script`), instalación limpia con `install.sh --from` y `--uninstall` (con y sin alias `crd`), los cinco comandos en humano y `--json`, `clean --apply` y `software --apply` en Docker con sudo NOPASSWD disponible y `/tmp/sudo.calls` vacío, `crewdeck` como root rechazado, `mo update` y `mo update --nightly` inertes desde el árbol de Crewdeck (H-22, H-34), `update-mole.sh check` sin cambios en el árbol (`git status` o `shasum` de `vendor/` y `contracts/` antes y después) y **los escenarios de 12.10 repetidos sobre el binario musl final**, con el candidato real de R20 como «paquete nuevo». GitHub real solo si A-05, A-06 y A-09 están concedidas y hay una release publicada; si no, `pendiente`. Parte macOS solo con A-01.

**Estado de la fase B: VERIFICADA CON PENDIENTES (2026-12-03, Cierre t_8fd5f47e).** Tarjetas: R22 t_31143b89, R8 t_93438bf6, R15 t_708dab45, R5 t_e8fbe452, R21 t_622a6e6a, R20 t_e9fb9759, R17 t_25548e06, R19 t_8aae8ecb (cambios necesarios) → correcciones R24 t_9bb88684, R25 t_03b1aca9, R26 t_754cd4d7 → R19b t_0edf77b1 (cambios menores, aplicados) → R9 t_6e342d72 (PASS).
- **Commits locales** en `main` (sin remoto, sin push; `git status` limpio): `d1c1d30` R15, `9523348` R8, `dcd20b9` R22, `7db5d14` R5, `a38343d` R17 (overrides), `beb2daa` R21, `84b6f33` R23 (reglas por ruta), `a653fbf` R20, `a32c6fd` R24 (tests), `2805b8b`, `196942d`, `8f1713b`, `e34317e`, `731cf87` R25, `4df51d6`, `217c9a1` R26 (anonimización), `0175815`, `93e4433`, `7ee3f96` (cambios menores de R19b). `git show --stat` de cada uno: solo rutas de su tarjeta (sección 8); `84b6f33` y `a38343d` tocan `cli/`, `analyze.rs` y `core/data/` con autorización expresa (D7 cerrada: R23 y R17).
- **Recomputado por el Orquestador (Docker `rust:1-bookworm`, repo `:ro`):** `cargo test --workspace --no-fail-fast --locked` = **180 tests, 0 fallos** (14 suites); `cargo fmt --check` y `cargo clippy --workspace --all-targets -D warnings` limpios. `cargo check --target aarch64-apple-darwin` **falla en Docker** (`ring` compila C con `-arch arm64`; ver D5) y **pasa nativo en el Mac** (`--all-targets --locked`, target en scratch, exit 0). `~/.local/share/crewdeck` no existe y `~/.local/bin` no contiene `crewdeck`, `crd` ni `mo`; tags de los clones intactos (`V1.75.0` = `9c8d45cf…`, `V0.8.0-linux` = `ad949843…`); ramas `crewdeck`: Mole `74b80d80`, Mole-linux `d3c58179`, solo commits locales.
- **R19:** primera pasada (a32c6fd) con 3 bloqueantes (B1 datos personales, B2 y B3 doctor) y D1-D7; corregidos por R25/R26. **R19b: sin bloqueantes**; 2 cambios menores aplicados (`93e4433`, `7ee3f96`); el riesgo menor de `doctor.rs:153` (`mo` dentro de `<datos>` fuera de `current`) lo cierra `0175815`.
- **R9 (HEAD 7ee3f96):** PASS en Debian arm64 y Arch x86_64 emulado (147 + 33 de root por matriz; 12.10 = 136 PASS), `/tmp/sudo.calls` vacío, `mo update` inerte, `update-mole.sh check` sin cambios (330 ficheros), macOS nativo `status`/`analyze --json` bien. **6b cerrado** (paquete de R20 `0.8.0-g185d865-cd1`). Resultado de R20: `linux` sobre `185d865` = REVISAR (10), `macos V1.75.0` = LISTO.
- **Decisiones:** D-05 implementada (emisor JSON `0002-json-events`); D-12 sin marcas (sin recorte); D7 cerrada; `clean` con tope 1200 s (cambio sobre P-04, recogido en `contracts/v1.md`); D2 resuelta documentando la excepción de `core status` (máx. 2 peticiones, H-38; sin SHA256SUMS), recogida en `contracts/`; `software --apply` humano ya no abre la TUI (macOS = `unsupported_on_platform`).
- **Discrepancias nuevas:** (1) Docker no compila `aarch64-apple-darwin` desde `beb2daa` (rustls/`ring` vía `ureq` 2.12.1; el plan H-40 citaba 3.5.2): el check de darwin se hace nativo en el Mac (D5, a decidir). (2) `docs/plan.md` del repo está anonimizado (`/Users/user`, `~/notes`) y la copia de Obsidian conserva las rutas reales: difieren solo en esas rutas, a propósito (R26). (3) `doctor` sale con 8 (`core_signature: sin firma`) mientras no haya clave pública embebida (D-17). (4) `mo update` no remite a `crewdeck core update` (menor). (5) macOS `clean --json` en vista previa dio el ítem `system` como `skipped/needs_privileges` y no `pending` (una muestra, sin confirmar). (6) R9 ejecutó `software --json` y `clean --json` (vista previa) en el Mac: Mole escribió cachés propias en `~/.cache/mole` y `~/.config/mole/clean-list.txt` (no se tocó `~/.local`). (7) Histórico: el usuario real aparece en 4 commits (`git log --all -S`) y el correo como autor en los commits locales y en 1 commit de `~/Developer/Mole` y 2 de `~/Developer/Mole-linux`; el árbol versionado está limpio. (8) El paquete de crewdeck lleva `NOTICE` (no `LICENSE`) y falta la línea de Linguist y shared-mime-info. (9) Cobertura R17: 99,55 % sobre `~` (>98 %).
- **`pendiente` (técnico, no bloquea):** A-01 en macOS (escenarios 1 a 12 de 12.10 en el Mac, que escribirían en `~/.local/share/crewdeck`); prueba contra GitHub real (A-05, A-06, A-09); `cargo check` de darwin reproducible en Docker; compilación x86_64 musl solo probada en emulación.
- **Espera al usuario:** A-02, A-05, A-06, A-07, A-08, A-09, D-03, D-12 (sin marcas), D-16, D-17 (clave minisign: sin ella `doctor` da 8), «Interfaz y gráficos»; D4 (`install.sh` sin minisign), D5, aceptar o no Mole `185d865` (REVISAR, avisos de `cmd/analyze` y etiqueta de `optimize`), reescribir el historial (filter-repo o squash) antes del primer push, **licencia** y datos personales de las muestras (inventario de apps y procesos conservado a propósito) antes de publicar.
- **Fase C (R10, R12, R14): BLOQUEADA, sin crear.**

### Fase C: app de escritorio macOS. BLOQUEADA

Igual que la v1: bloqueada por la sección de interfaz, A-02, D-05, D-06, D-08 y D-09 (D-01 cerrada por U-05). Solo macOS.

**Desviación aceptada de la maqueta (C9).** Los monigotes en pixel art tienen dos fotogramas que se alternan solo con el cursor encima (y no con «reducir movimiento»): lo pidió el usuario y se mantiene aunque la maqueta los dibuja quietos. Se pintan a múltiplos enteros de la rejilla de 32 px en píxeles de pantalla según `displayScale`: pasos de 16 pt en retina y de 32 pt en 1x (mínimo un paso).

**Pantalla «Agentes (MCP)» (M2).** Ruta nueva `agentes` en `app-mac/` (naranja `#FF6A00`, ⌘6, entre los ayudantes y Diagnóstico en la barra lateral, con su monigote pixel `agentes.txt` como los cinco de C9). Sin servidor en segundo plano: la app solo lanza `crewdeck mcp` cuando se pulsa «Probar conexión».
- **Servidor:** ruta absoluta del `crewdeck` que usa la app (`Helpers/crewdeck` del bundle o `~/.local/bin/crewdeck`, mismo `Locator` que el resto) o el aviso de binario ausente con las rutas miradas. Contrato MCP: la app espera `mcp_schema_version` 1 y muestra el que informa el servidor tras la prueba.
- **Conectar:** bloques para Claude Desktop (JSON), Claude Code (`claude mcp add crewdeck -- <ruta> mcp`) y Hermes (YAML), con la ruta absoluta correcta (entrecomillada si lleva espacios) y botón Copiar con confirmación «Copiado ✓».
- **Permisos:** interruptor «Permitir que los agentes apliquen limpiezas» (`[mcp] allow_apply`), apagado por defecto. Activarlo muestra primero una confirmación con el riesgo (`APLICAR` no frena a un agente malicioso); desactivarlo es inmediato. Solo se edita esa clave de `~/.config/crewdeck/config.toml`: el resto del fichero (tokens incluidos) se conserva byte a byte y se escribe de forma atómica (temporal + `rename`, mismos permisos). Si `mcp` está definido de una forma que no se puede editar sin duplicar claves (`mcp.allow_apply = …`, tabla en línea), la app no escribe y lo dice.
- **Registro:** las últimas 8 entradas de `~/.local/share/crewdeck/mcp-audit.log`, solo lectura.
- **Probar conexión:** `crewdeck mcp` como proceso hijo, `initialize` + `tools/list` (10 s de margen) y lista de herramientas con su marca de solo lectura o destructiva; no llama a ninguna. Un `crewdeck` anterior al servidor se explica en claro.
- **Pruebas:** Kit (`McpTests`: bloques, edición de `config.toml`, registro, sonda contra servidores falsos de shell) y UI (`AgentesTests`, con `StubMcpProbe`, carpeta temporal y ejecutable falso); nunca el `crewdeck` real. Capturas: `CrewdeckSnapshots --out <dir> --agentes`.
- **No hecho en v1:** entrada en Diagnóstico (el `doctor` no conoce MCP; se accede por la barra lateral o ⌘6), aviso en la app de que el servidor de un agente ya conectado está obsoleto tras cambiar `allow_apply`, y comprobar versión mínima del servidor distinta de `mcp_schema_version`.

---

## 7. Recorte del fork Linux para un mini PC o servidor (D-12, la marca el usuario)

### 7.1 Coste por nivel

| Nivel | Cómo | Diff contra upstream | Rebase | Reversible | Límites |
|---|---|---|---|---|---|
| **0. Configuración** | Lista negra de `clean` (`~/.config/mole/whitelist`, etiquetas) que escribe el instalador; no pasar opciones como `--gpu-shaders`; no exponer un subcomando en `crewdeck`. | Ninguno | Gratis | Sí, editando un fichero | Solo reglas de `clean` y subcomandos. Lo saltado aparece como «skipped (whitelist)». El fichero es compartido con un Mole oficial. |
| **1. Parche mínimo** | Una guarda o una línea fuera por elemento (p. ej. quitar `run_task "Icon Cache Refresh" task_icon_cache` de `bin/optimize.sh`), en `vendor/patches/linux/`. | 1 a 3 líneas por elemento | Conflicto solo si upstream toca esas líneas | Sí, quitando el parche | Hay que ajustar el bats afectado. |
| **2. Borrar código** | Eliminar funciones, ficheros o colectores Go. | Grande | Conflicto en cada cambio de upstream en la zona; tests rotos | Difícil | No compensa: H-24 dice que casi todo ya es inerte sin escritorio. |

**Recomendación:** nivel 0 por defecto, nivel 1 solo para tareas que **actúan** (no las que solo informan) y que el usuario no quiera ni ver, nivel 2 nunca. «No empaquetar» no aporta: `build-release.sh` ya deja fuera docs, imágenes y tests (H-20).

### 7.2 Tabla para marcar

Marca en la columna «Usuario»: **R** recortar, **C** conservar, **D** decidir más tarde. «Propuesta» es mi recomendación; «Nivel» es cómo se recortaría si marcas R.

| # | Elemento | Qué hace / evidencia | En servidor sin escritorio | Propuesta | Nivel | Usuario |
|---|---|---|---|---|---|---|
| 1 | TUI: menú principal, selectores, teclas, colores, gato de `status` | `mole`, `lib/ui/menu_paginated.sh`, `cmd/*/view.go` | Se usa en modo humano (U-04) | **Conservar** (decidido por el usuario) | n/a | C |
| 2 | Cachés de navegadores y perfiles (Chromium, Chrome, Brave, Edge, Vivaldi, Firefox, Zen) | `lib/clean/rules.sh:70-80, 198` | Inerte si no hay carpetas | Conservar | 0 | |
| 3 | Apps Electron (VS Code, Cursor, Obsidian, Discord, Slack…) | `mole_electron_app_rules` | Inerte | Conservar | 0 | |
| 4 | Otras apps de escritorio: Thunderbird, Telegram, GNOME Software, WebKitGTK, miniaturas | `mole_app_cache_rules`, `mole_webkitgtk_rules`, regla «Thumbnails» (`rules.sh:83`) | Inerte | Conservar | 0 | |
| 5 | Cachés de shaders de GPU (Mesa, NVIDIA, Steam, Lutris) | `mole_gpu_shader_rules`; solo con `--gpu-shaders` | Inerte | **Recortar** (no se pasa la opción) | 0 | |
| 6 | Juegos (Lutris, Wine) | `mole_game_cache_rules` | Inerte | Conservar | 0 | |
| 7 | Herramientas de desarrollo (unas 60 reglas: npm, cargo, go, uv, pip, gradle…) | `mole_developer_rules` | Útil si el mini PC compila o corre servicios | Conservar | 0 | |
| 8 | Restos de compilación de AUR (yay, paru) | `rules.sh` «Package builds» | Útil en Arch | Conservar | 0 | |
| 9 | Flatpak: cachés de apps, runtimes sin usar (usuario), informe del sistema | `mole_flatpak_cache_rules`, `clean_flatpak_unused`, `report_system_flatpak_unused` | Inerte si no hay `flatpak` | Decidir según D-03 | 0 | |
| 10 | Snap: cachés de apps e informe de revisiones | `mole_snap_cache_rules`, `report_snap_revisions` | Inerte si no hay `snapd` | Decidir según D-03 | 0 | |
| 11 | Papelera | `clean_trash` | Útil | Conservar | n/a | |
| 12 | Informe de cachés grandes desconocidas, core dumps y espacio de contenedores | `report_unknown_caches`, `report_coredumps`, `report_container_storage` | Útil en servidor (Docker) | Conservar | n/a | |
| 13 | Pasos de sistema (`paccache`, `apt-get autoclean`, `journalctl`) | `clean_system_sudo_items` | Se omiten por P-09; la vista previa los mide | Conservar como informe | n/a | |
| 14 | `optimize`: caché de fuentes | `task_fonts`; inerte sin `fc-cache` | Inerte | Conservar | 1 | |
| 15 | `optimize`: lanzadores rotos, autostart y comandos de Hyprland | `task_launchers`, `task_autostart` | Casi siempre vacío | Decidir | 1 | |
| 16 | `optimize`: caché de iconos | `task_icon_cache` | Casi siempre vacío | Decidir | 1 | |
| 17 | `optimize`: `VACUUM` de bases de datos de navegador | `task_browser_dbs` | Inerte | Conservar | 1 | |
| 18 | `optimize`: servicios fallidos | `task_services` | **Muy útil** | Conservar | n/a | |
| 19 | `optimize`: paquetes huérfanos, lock de pacman, pacnew/dpkg-dist, rebuild AUR, ficheros sin dueño, autoremove y configuraciones residuales de apt | `task_orphans` … `task_apt_residual` | Útil (solo informa) | Conservar | n/a | |
| 20 | `optimize`: TRIM | `task_trim` | Útil en SSD | Conservar | n/a | |
| 21 | `optimize`: gestores de energía en conflicto (TLP, power-profiles-daemon…) | `task_power` | Poco probable en servidor | Decidir | 1 | |
| 22 | `optimize`: permisos del home y enlaces rotos | `task_home_ownership`, `task_broken_symlinks` | Útil | Conservar | n/a | |
| 23 | `status`: baterías y baterías de periféricos Bluetooth | `metrics_battery.go` (`collectBatteries`, `collectPeripherals`) | Listas vacías | Conservar (recortar Go no compensa) | 2 | |
| 24 | `status`: GPU (DRM, NVIDIA, Intel) | `metrics_gpu.go`, `metrics_drm.go` | Útil con iGPU | Conservar | 2 | |
| 25 | `status`: apps más activas agrupadas por lanzador, proxy/TUN | `metrics_apps.go`, `metrics_network.go` | Útil | Conservar | n/a | |
| 26 | `uninstall`: pacman, AUR, apt, Snap, Flatpak de sistema | `bin/uninstall.sh:605-705` | Listar sí; quitar exige root (P-09) | Conservar (lista con `needs_privileges`) | n/a | |
| 27 | `uninstall`: Flatpak de usuario, AppImage, webapps y TUI de Omarchy, restos | idem | Lo único que se puede quitar sin root | Conservar | n/a | |
| 28 | `purge` (salida de compilación de proyectos) | `bin/purge.sh` | Útil si se desarrolla allí; no está en el contrato de v1 | Conservar en `mo`, sin exponer en `crewdeck` | 0 | |
| 29 | `history` | `bin/history.sh` | Útil | Conservar | n/a | |
| 30 | `update`, `remove` y aviso de actualización | `bin/update.sh`, `bin/remove.sh`, `lib/core/update_notice.sh` | Inertes fuera de `~/.local/share/mole` (H-22) | Conservar (inertes); R2 confirma `remove` | 1 | |

---

## 8. Reparto Kanban

Rutas relativas a `/Users/user/Developer/crewdeck` salvo indicación. Como mucho 4 tarjetas en paralelo. Todas con `tenant="personal"`. Modelo: **alto** = el más capaz; **medio** y **mecánico** admiten uno menor.

| Id | Ola | Asignado | Modelo | Objetivo | Depende de | Autorización | Rutas permitidas | Aceptación | Evidencia |
|---|---|---|---|---|---|---|---|---|---|
| R1 | A1 | programador-p | alto | Mole macOS: recon, muestras, auditoría de sudo con el `sudo` falso, D-05 macOS, árbol mínimo del paquete y guarda de `mo update` (P-18) (A.1) | n/a | Ninguna nueva (P-07 si falta A-03) | `~/Developer/Mole/**`; `docs/recon/mole-macos.md`; `contracts/samples/macos/**`; `vendor/patches/macos/**` | Informe con tabla subcomando × `--json`/`--dry-run`/sin TTY/sudo, auditoría de sudo con ficheros:línea y recomendación, D-05 con coste, P-18 con parche probado en Docker o razón para no hacerlo; ni una ejecución sin `--dry-run` salvo lecturas; `mo update` nunca en el Mac | Ficheros (o adjuntos) + `git -C ~/Developer/Mole rev-parse HEAD` + comandos |
| R2 | A1 | programador-p | alto | Mole Linux en Docker: compilación, muestras Debian/Arch, parche `0001-no-sudo` con prueba de no escalada, inventario para la sección 7, D-05 Linux (A.2) | n/a | Ninguna nueva (P-07) | `~/Developer/Mole-linux/**`; `docs/recon/mole-linux.md`; `contracts/samples/linux/**`; `vendor/patches/linux/**` | Muestras con y sin TTY como no root; `bats` del fork pasa con el parche; `/tmp/sudo.calls` vacío con `MOLE_NO_SUDO=1` y no vacío sin ella | Ficheros (o adjuntos) + transcripción Docker + `git format-patch` |
| R4 | A2 | programador-p | alto | Contrato v1 con las muestras de los dos SO (incluidos `core` y `doctor`), `contracts/core-package.md` y workspace completo con `core`/`doctor` conectados a módulos vacíos (A.3) | R1, R2 | **A-03** | `.` (creación), `Cargo.toml`, `core/**`, `cli/**`, `contracts/v1.md`, `contracts/core-package.md`, `docs/plan.md`, `vendor/**`, `NOTICE`, `.gitignore` | `cargo test` y `cargo check --target aarch64-apple-darwin` pasan en Docker; `status --json` sale con 4; como root sale con `run_as_root`; `core status --json` y `doctor --json` devuelven `not_implemented` | Salidas + JSON de error + `tree -L 3` |
| R18 | A3 | lector-p | alto | Revisión del contrato, el esqueleto y el parche de sudo (`ponytail-review`) | R4 | n/a | Solo lectura | Aprobado o lista de cambios; cada campo con origen en muestra de su SO o `null` justificado | Informe en la tarjeta |
| R22 (v4.1) | B1 | programador-p | alto | Emisor JSON de `clean` y `optimize` en los dos forks (D-05 cerrada): parches `0002-json-events.patch` por SO, tests bats, muestras `clean-json`/`optimize-json` | R18 | A-04 (solo ramas locales `crewdeck` de los clones de Mole) | `~/Developer/Mole/**`, `~/Developer/Mole-linux/**`, `vendor/patches/{macos,linux}/0002-*.patch`, carpetas nuevas `contracts/samples/{macos,linux/*}/{clean,optimize}-json/`, `docs/recon/d05-emisor.md` | Con `--json` `mo clean` y `mo optimize` (dry-run) imprimen JSON válido con los ítems de `ActionReport` de `contracts/v1.md`; sin `--json` la salida no cambia; bats del fork pasan; `git am` de los parches sobre el tag da el mismo árbol | Parches, transcripciones Docker y muestras |
| R5 | B1 | programador-p | alto | `MoleBackend` único (macOS y Linux), mapeos y P-08 a P-10; muestras por `CREWDECK_SAMPLES`; resolución C-20 y API pública para R21 (`mole_command`, `status_json`, `analyze_json`, `nosudo::ensure`) | R18, R22 (D-05 cerrada), R15 | A-01 para la parte macOS real (R5 instala rustup de usuario si falta) | `core/src/backend/**`, `core/tests/mole_*.rs`; excepción v4.1: `core/src/contract.rs` (campos privados de `ActionReport`/`SoftwareReport`), `contracts/v1.md` §7 (frase de la excepción) y, solo si lo exige ese cambio, `cli/src/main.rs` | Tests de mapeo de los dos SO en Docker, también con `CREWDECK_SAMPLES` apuntando a otra carpeta; `status_json` y `analyze_json` probados con un `mo` fuera de `current`; bloque no root de la sección 4 pasa con el árbol de R2 | Salida de tests + transcripción Docker |
| R8 | B1 | programador-p | medio | Compilación de Mole (P-02, con `--lock`/`--patches`/`--out` y salida 20), **paquetes** (`--package`, `--sign`, `--build-rev`; 12.2 a 12.4 y 12.7), binario musl con clave pública y origen por defecto opcionales, y recorte marcado (D-12) | R18, D-12 (si no está, sin recorte) | Claves minisign solo de prueba. A-01 no hace falta: la parte macOS es empaquetar en Docker y probar el `mo` desempaquetado en el Mac (sección 5) | `scripts/**` salvo `scripts/update-mole*`, `vendor/**`, `share/**`, `keys/**` (solo `README.md`; nunca una clave) | `build-mole.sh linux --package` y `macos --package` generan `dist/core/<so>/` válido según `contracts/core-package.md` (comprobación con `jq` y `sha256sum -c`); `--sign` con clave de prueba produce una firma que `minisign -V` acepta; la fuente de cada release se descomprime y compila igual; un parche roto hace salir con 20; paquete macOS desempaquetado en el scratch del Mac responde a `--version` y `status --json` | `tree` y `manifest` de los dos SO, transcripciones Docker y del Mac |
| R15 | B1 | programador-p | medio | Licencias (0.5) + clasificador completo y generador (1b.2-1b.5 + C-11) | R18 | n/a | `core/src/filetype.rs`, `core/data/**`, `core/tests/filetype_*.rs`, `tools/gen_filetypes/**`, `docs/recon/licencias.md` | Veredicto de licencias con enlace; tests de 1b pasan en Docker | Salida de `cargo test` + generador |
| R17 | B2 | programador-p | mecánico | Cobertura sobre `~` y overrides hasta ≥ 98 % de bytes (1b.6) | R15 | **A-01** | `core/data/filetypes.overrides.toml` | `crewdeck filetypes coverage ~` ≥ 98 % | Informe antes y después |
| R21 | B2 | programador-p | alto | `crewdeck core status\|update\|rollback`, `crewdeck doctor` e `install.sh` (sección 12, C-17 v4, ficha 8.3) | R5, R8 | Ninguna nueva: todo en Docker con orígenes locales; claves de prueba. Parte macOS real con A-01. GitHub real nunca | `core/src/pkg/**`, `core/src/doctor.rs`, `core/tests/pkg_*.rs`, `core/tests/doctor_*.rs`, `core/tests/fixtures/pkg/**`, `core/Cargo.toml` (solo dependencias), `install.sh`, `tests/docker/core/**` | Los 12 escenarios de 12.10 pasan en Docker Debian arm64 como no root con sudo NOPASSWD disponible y `/tmp/sudo.calls` vacío; `cargo test` pasa | Transcripción por escenario con código de salida, JSON y `ls -l` de `current`/`previous` antes y después |
| R20 | B2 | programador-p | medio | `scripts/update-mole.sh` (`check`, `linux`, `macos`, `accept`) y `docs/update-mole.md` (P-13, sección 10, ficha 8.2); el candidato incluye el paquete | R5, R8 | Ninguna nueva. Sin A-01: en macOS solo hasta paquete, muestras y tests de mapeo en Docker. `accept` solo en una copia del repo | `scripts/update-mole.sh`, `scripts/update-mole/**`, `docs/update-mole.md`, `contracts/samples/candidates/**` (solo carpetas nuevas) | Ciclo Linux completo en Docker de `V0.8.0-linux` a la punta de `linux` (o al tag más nuevo) con informe real y paquete candidato; conflicto forzado que sale con 20 y nombra el parche; `accept` probado en copia; `vendor/` y muestras vigentes idénticos antes y después; `check` no cambia nada | `REPORT.md` real, transcripciones, `shasum` antes y después |
| R19 | B3 | lector-p | alto | Revisión independiente del diff completo (CLI, parches de Mole, `build-mole.sh`, `install.sh`, `update-mole.sh`, `core/src/pkg/**`, `doctor.rs`) con foco en el camino de actualización | R5, R8, R15, R20, R21 | n/a | Solo lectura | Veredicto o lista de cambios; P-08 sin huecos; `update-mole.sh` solo escribe en sus rutas; los puntos de actualización de la fase B (R19) comprobados uno a uno | Informe en la tarjeta |
| R9 | B4 | tester-p | medio | Verificación integral del CLI (fase B, último punto), con los escenarios de 12.10 sobre el binario final | R19 (y R17 si se hizo) | A-01 para la parte macOS; GitHub real solo con A-05, A-06 y A-09 | Solo lectura del repo; contenedores efímeros | Todos los puntos de R9 pasan en la matriz D-03 | Informe con comandos, códigos de salida y JSON |
| R10 | C (bloq.) | programador-p | alto | App: proyecto Xcode, `CLIBridge`, modelos y pantallas de lectura | R9 + bloqueos fase C | A-02 | `app-mac/**` | Se fija al desbloquear | n/a |
| R12 | C (bloq.) | programador-p | alto | Pantallas destructivas, permisos, `install.sh` desktop/both | R10, D-05, D-06 | A-02 | Se fija al desbloquear | Se fija al desbloquear | n/a |
| R14 | C (bloq.) | tester-p | medio | Verificación final con app | R12 | A-02 | Solo lectura | Fase 7 completa | Informe final |

**Olas:**
- **A1:** R1 ‖ R2 (clones separados, sin rutas comunes). **A2:** R4. **A3:** R18.
- **B1 (v4.1, Checkpoint A):** R22 ‖ R8 ‖ R15, y R5 cuando terminan R22 y R15 (R5 consume el emisor de R22 y evita colisión de `cargo` con R15; R8 sigue en paralelo con R5). Original v4: R5 ‖ R8 ‖ R15 (rutas disjuntas; `Cargo.toml` y `cli/**` solo los toca R4). R5 espera a D-05 solo para `clean`/`optimize --json`; si D-05 no está, entrega el resto y deja esos dos como `unsupported` documentado. **B2:** R21 ‖ R20 ‖ R17 (rutas disjuntas: `core/src/pkg/**` + `core/src/doctor.rs` + `core/Cargo.toml` + `install.sh` + `tests/docker/core/**`, frente a `scripts/update-mole*` + `docs/update-mole.md` + `contracts/samples/candidates/**`, frente a `core/data/filetypes.overrides.toml`; sin A-01, B2 es R21 ‖ R20). **B3:** R19. **B4:** R9.
- R21 y R20 van en paralelo porque no se necesitan para su aceptación: R21 fabrica su «paquete nuevo» con `build-mole.sh --lock <lock con la punta de linux> --package` (R8), y R20 prueba la no escalada sobre el paquete candidato desempaquetado. Si al terminar R20 ya existe el binario musl de R21, R20 añade `crewdeck core update --from <candidato>` (paso 6b); si no, lo deja `pendiente (R21)` y R9 lo cubre.
- Si R18 o R19 piden cambios, el Orquestador devuelve el trabajo a la tarjeta autora.
- `tester-p` interviene una vez, en R9, sobre el CLI integrado; cada programador ejecuta sus tests antes de entregar.

**Por qué 15 filas (una más que el objetivo de 14):** `crewdeck core` + `doctor` + `install.sh` es un dominio nuevo con superficie de seguridad propia (descarga, verificación, sustitución atómica de lo que se ejecuta). Fundirlo con R5 obligaría a esperar a los paquetes de R8 y alargaría B1; fundirlo con R20 mezclaría bash de desarrollo y Rust de ejecución en una sola sesión demasiado grande; fundirlo con R8 repetiría el problema con `install.sh` y Rust. `doctor` y `install.sh` sí se funden en R21 porque comparten módulo y pruebas. Tres de las 15 filas (R10, R12, R14) son de la fase C, bloqueada.

**Filas mecánicas:** R17. **Medias:** R8, R15, R20, R9, R14. **Modelo más capaz:** R1, R2, R4, R18, R5, R21, R19, R10, R12.

**Coste (v4.1, +R22 al cerrar D-05): 16 tarjetas en total (13 repartibles y 3 bloqueadas), 4 en la primera fase (R1, R2, R4, R18).** Asignados: `programador-p` 11 (R1, R2, R4, R5, R8, R15, R17, R20, R21, R10, R12), `lector-p` 2 (R18, R19), `tester-p` 2 (R9, R14).

### 8.1 Fichas de la fase A (texto para el cuerpo de cada tarjeta)

**R1 · programador-p · Mole macOS: recon, muestras y sudo**
> Proyecto Crewdeck: CLI Rust con un único backend que ejecuta Mole (`main` en macOS, `linux` en Linux) y lo traduce a un contrato JSON propio. Plan: `~/notes/journal/Personal/Apps/Ayudantes (app Mac)/Planes/2026-11-30-crewdeck-plan-ejecutable-v4.md`, secciones 2, 3.2 y 6 (A.1). Regla del usuario: Crewdeck nunca usa ni pide sudo.
> 1. `git clone https://github.com/tw93/Mole ~/Developer/Mole && git -C ~/Developer/Mole switch -c crewdeck V1.75.0`. Sin fork en GitHub ni push.
> 2. Binarios Go sin instalar Go en el Mac: `golang:1.26` con `CGO_ENABLED=0 GOOS=darwin GOARCH=arm64` (o binarios de la release `V1.75.0` verificados con `SHA256SUMS`). Comprueba el nombre esperado en `mole`/`lib/`.
> 3. Reubicación: copia `mole`, `mo`, `bin/`, `lib/` a dos directorios temporales (uno imitando `Contents/Resources/mole/`) y ejecuta `status --json` en ambos. Comprueba si `install.sh --prefix` enlaza `mo` en el `PATH`.
> 4. Muestras en `contracts/samples/macos/` (stdout, stderr, código de salida), con `MO_NO_OPLOG=1` y `perl -e 'alarm 300; exec @ARGV'`: `status --json`, `analyze --json ~/Downloads`, `analyze --json`, `history --json`, `uninstall --list`, y `clean`, `optimize`, `installer`, `uninstall` con `--dry-run`, cada una sin TTY (`</dev/null`) y con TTY (`script -q /dev/null …`).
> 5. Sudo: crea `/tmp/nosudo/sudo` (`#!/bin/sh` + `echo "crewdeck: sudo bloqueado" >&2; exit 1`, ejecutable). Repite las cuatro `--dry-run` con `PATH=/tmp/nosudo:$PATH` y compara. Lista cada llamada a sudo de `lib/` y `bin/` (fichero:línea, sonda o uso, ruta absoluta o no). Recomienda si basta el `PATH` o hace falta un parche `MOLE_NO_SUDO` en `main`, con su tamaño.
> 6. Prohibido: cualquier subcomando sin `--dry-run` salvo `status`, `analyze --json`, `history` y `uninstall --list`; instalar nada en el Mac; teclear contraseñas (si aparece un prompt de sudo, aborta y anótalo).
> 7. `docs/recon/mole-macos.md`: compilación, reubicación, tabla subcomando × `--json`/`--dry-run`/sin TTY/sudo, auditoría de sudo, campos reales de `status` (¿hay `peripherals`, `top_apps`, `restart_reason`? ¿qué trae `hardware`?) y de `uninstall --list` (¿`size` es texto o número?), y D-05: dónde añadir salida JSON a `clean`, `optimize`, `installer` y `uninstall` (ficheros:línea), coste y recomendación frente a parsear texto.
> 8. Árbol mínimo para el paquete macOS (H-37): con la reubicación del paso 3, prueba qué ficheros hacen falta para `status --json`, `analyze --json`, `clean --dry-run` y `uninstall --list` (¿basta `mole`, `mo`, `bin/`, `lib/` más `bin/analyze-go` y `bin/status-go`?). Anótalo en el informe: R8 lo usa para empaquetar.
> 9. `mo update` en macOS (H-36, P-18): en `V1.75.0`, `update_mole` (`lib/manage/update.sh:1240`) actualiza el directorio desde el que se invoca `mole`. Confírmalo leyendo el código (también `resolve_mole_source_path` y `check_for_updates`), **sin ejecutar `mo update` en el Mac**. Redacta `vendor/patches/macos/0001-no-self-update.patch`: al principio de `update_mole`, si existe `.crewdeck-manifest.json` en la raíz del árbol (la de `mole`), `log_error "Managed by Crewdeck: use crewdeck core update"` y `exit 1`; valora la misma condición al principio de `check_for_updates` (sin red). Pruébalo en Docker `debian:bookworm` cargando `lib/manage/update.sh` con bash, con `curl` y `sudo` sustituidos por registradores: con el marcador sale con 1 y los registradores quedan vacíos; sin el marcador llega a intentar la red (registrador de `curl` no vacío). Si no es viable o no hace falta, explícalo con ficheros:línea.
> Si `/Users/user/Developer/crewdeck` no existe, entrega como adjuntos con esos nombres. Cierra con `kanban_complete` indicando el `HEAD` del clon.

**R2 · programador-p · Mole Linux: muestras, parche sin sudo e inventario**
> Proyecto Crewdeck (ver R1). Plan: misma ruta, secciones 2, 3.2 (P-08, P-09), 6 (A.2) y 7. Todo en contenedores Docker efímeros, siempre como usuario no root; nada se instala en el Mac. Regla del usuario: Crewdeck nunca usa ni pide sudo; los pasos de Mole que lo necesitan se omiten y se informan.
> 1. `git clone --branch linux https://github.com/tw93/Mole ~/Developer/Mole-linux && git -C ~/Developer/Mole-linux switch -c crewdeck V0.8.0-linux` (commit `ad94984393f3`). Compila con `scripts/build-release.sh 0.8.0` dentro de `golang:1.26`.
> 2. Muestras en `contracts/samples/linux/debian-arm64/` (`debian:bookworm`) y `contracts/samples/linux/arch-amd64/` (`archlinux:latest --platform linux/amd64`), stdout/stderr/código por separado, `MO_NO_OPLOG=1`, `timeout 300`: `status --json`, `analyze --json ~`, `analyze --json`, `history --json`, `uninstall --list` (instala antes un paquete del sistema y, si puedes, un Flatpak de usuario), `clean --dry-run`, `optimize --dry-run`, `uninstall --dry-run <app>`, `purge --dry-run`; cada una sin TTY (`</dev/null`) y con TTY (`script -qec '…' /dev/null`). Ejecuta Mole desde un directorio que no sea `~/.local/share/mole`.
> 3. Parche: en `lib/core/common.sh`, primera línea de `mole_sudo_ready`: `[[ "${MOLE_NO_SUDO:-}" == 1 ]] && { MOLE_SUDO_FAILED=true; return 1; }`; en `bin/clean.sh`, en `prompt_for_system_clean` tras la guarda de `DRY_RUN`: `[[ "${MOLE_NO_SUDO:-}" == 1 ]] && return 0`. Añade casos a `tests/clean.bats` y `tests/uninstall.bats` y pasa `bats tests/` en Docker. Genera `vendor/patches/linux/0001-no-sudo.patch` con `git format-patch` (o `git diff` si no se permiten commits en el clon).
> 4. Prueba de no escalada en Debian: usuario `u` con `NOPASSWD:ALL`, `/usr/bin/sudo` sustituido por un registrador que anota sus argumentos en `/tmp/sudo.calls` y llama al real. Con `MOLE_NO_SUDO=1`: `mo clean` real (sin TTY) y `mo uninstall --yes <paquete apt>` dejan `/tmp/sudo.calls` vacío y muestran «skipped without sudo» y «Needs admin access, not removed». Sin la variable, el registro no queda vacío. Guarda las dos transcripciones.
> 5. `docs/recon/mole-linux.md`: dependencias mínimas de Mole en la máquina; etiquetas exactas de los pasos que piden root (vista previa y real); qué filas de la tabla 7.2 aparecen de verdad en `clean --dry-run` y `optimize --dry-run` sin escritorio; confirmación de que `mo update` y `mo remove` no hacen nada fuera de `~/.local/share/mole`; D-05 Linux: coste de un emisor JSON en `report_line`/`skip_line`/`review_line`/`group_flush` (`bin/clean.sh`) y `opt_line`/`opt_warn`/`opt_hint`/`opt_outcome` (`lib/optimize/tasks.sh`), ficheros:línea, frente a parsear texto con `NO_COLOR=1`.
> Prohibido: recortar nada de la sección 7 (lo decide el usuario); `-y`, `--noconfirm`, `autoremove`.
> Si el repo de Crewdeck no existe, entrega como adjuntos con esos nombres. Cierra con `kanban_complete` indicando el `HEAD` del clon.

**R4 · programador-p · Contrato v1 y esqueleto** (requiere A-03)
> Proyecto Crewdeck. Plan: misma ruta, secciones 2, 3, 4, 6 (A.3) y 12; arquitectura del borrador 6.1-6.4 salvo que en v2 no hay backend nativo de Linux. Entradas: `docs/recon/mole-{macos,linux}.md`, `contracts/samples/**`, `vendor/patches/linux/0001-no-sudo.patch` y, si existe, `vendor/patches/macos/0001-no-self-update.patch` de R1 y R2 (en disco o adjuntos).
> 1. Antes de crear nada, recomprueba el nombre (H-35): `curl -s -o /dev/null -w '%{http_code}' https://crates.io/api/v1/crates/crewdeck` (404 = libre), `https://formulae.brew.sh/api/formula/crewdeck.json` y `…/api/cask/crewdeck.json` (404), búsqueda de repos de GitHub con «crewdeck» en el nombre, y `command -v crewdeck crd`. Si algo cambió respecto a H-35, anótalo en la entrega y sigue; no reserves nada en ningún registro. Después `mkdir -p /Users/user/Developer/crewdeck && git -C … init -b main`. Sin commits salvo que la tarjeta diga que A-04 está concedida. Copia el plan v4 a `docs/plan.md`.
> 2. `contracts/v1.md` a partir del borrador 6.2 y las muestras de los dos SO. Reglas: campo que una fuente puede omitir = `Option`/`null`, nunca inventado; `ItemStatus` = `pending|done|skipped|failed`; paso que pide root = `skipped` con `detail = "needs_privileges"` y `data.needs_privileges = true`, código 0 si lo demás fue bien y 3 solo si nada de lo pedido se pudo hacer por privilegios; `software` = apps en los dos SO con `id = "app:<uninstall_name>"`; `analyze` sin ruta = `$HOME`; error `run_as_root` si `geteuid() == 0`. Origen de cada campo por SO. Añade `core status`, `core update`, `core rollback` y `doctor` copiando 12.8 y 12.9 (envoltorios, campos, errores y códigos 6, 7, 8 y 9, reservados solo para ellos) y `--version` según C-19. Copia 12.2, 12.3 y 12.4 a `contracts/core-package.md`.
> 3. Workspace según A.3: paquetes `crewdeck-core` (`core/`) y `crewdeck-cli` (`cli/`, binario `crewdeck`), versión común en `[workspace.package] version = "0.1.0"`; config por defecto `~/.config/crewdeck/config.toml` con `core_source` y `mole_path` opcionales; dependencias `clap` (derive), `serde`, `serde_json`, `toml`, `thiserror` 2, `libc` (`geteuid` y más tarde `flock`), `wait-timeout`; sin `walkdir`. `core/src/contract.rs` con la línea exacta `pub const SCHEMA_VERSION: u32 = 1;`. `core/src/backend/mole.rs` stub, `core/src/backend/mole_map/{mod,status,analyze,software}.rs` vacíos sin `cfg`, `filetype.rs` stubs, `core/src/pkg/mod.rs` y `core/src/doctor.rs` con las firmas públicas de 12.8 y 12.9 devolviendo `not_implemented` (código 4), `cli/src/main.rs` completo (incluidos `core status|update|rollback`, `doctor` y `--version`) con la comprobación de root y `filetypes coverage` oculto, hook interactivo en el trait. `vendor/mole.lock` con `V1.75.0`/`9c8d45cfa256df5fdce8c804e28b6b486bd6efaf` y `V0.8.0-linux`/`ad94984393f328100a1f9ba7dcb0d1dcdcd44782`; los parches en `vendor/patches/<so>/`. Tras esta tarjeta nadie más toca `Cargo.toml` (raíz) ni `cli/src/**` en la fase B; `core/Cargo.toml` solo lo toca R21 en la ola B2, para sus dependencias.
> 4. Tests de error (incluidos `run_as_root` y los de 12.8), contrato y config; `core status --json` y `doctor --json` devuelven `not_implemented`. Verificación: los dos primeros comandos Docker de la sección 4; `status --json` imprime `unsupported_on_platform` y sale con 4; como root (`docker run` sin `useradd`) sale con `run_as_root`.
> Cierra con `kanban_complete` adjuntando las salidas.

**R18 · lector-p · Revisión del contrato, el esqueleto y el parche**
> Proyecto Crewdeck en `/Users/user/Developer/crewdeck`. Plan: misma ruta. Solo lectura; usa `ponytail-review`.
> Revisa `contracts/v1.md` contra `contracts/samples/{macos,linux}/**` y `docs/recon/*.md`: todo campo con origen por SO o `null` justificado; diferencias de `status` y `uninstall --list` entre SO absorbidas con `Option`; códigos de salida coherentes con `error.rs` y con la regla de `needs_privileges`. Revisa el esqueleto (reejecuta los dos comandos Docker de la sección 4): sin `platform/linux`, sin dependencias de más, rutas disjuntas para la fase B (`core/src/backend/**`; `scripts/**` + `vendor/**` + `keys/**`; `filetype.rs` + `core/data/**`; `core/src/pkg/**` + `core/src/doctor.rs` + `install.sh`), `contracts/v1.md` y `contracts/core-package.md` coherentes con las secciones 12.2 a 12.9 del plan. Revisa `vendor/patches/linux/0001-no-sudo.patch`: solo las dos guardas, sin tocar reglas de seguridad de Mole, con tests; y, si existe, `vendor/patches/macos/0001-no-self-update.patch`: solo la guarda de P-18.
> Cierra con `kanban_complete` (aprobado) o con la lista de cambios concretos para la tarjeta autora.

### 8.2 Ficha de R20 (fase B, ola B2; el resto de la fase B se detalla al cerrar A)

**R20 · programador-p · Actualización de Mole: `scripts/update-mole.sh` y `docs/update-mole.md`** (tras R5 y R8)
> Proyecto Crewdeck en `/Users/user/Developer/crewdeck`: CLI Rust que ejecuta un Mole parcheado (rama `main` en macOS, `linux` en Linux) fijado en `vendor/mole.lock`, con parches propios en `vendor/patches/<so>/` (al menos `linux/0001-no-sudo.patch`, que hace que Mole no use sudo con `MOLE_NO_SUDO=1`). Plan: `~/notes/journal/Personal/Apps/Ayudantes (app Mac)/Planes/2026-11-30-crewdeck-plan-ejecutable-v4.md`, secciones 2 (H-22, H-28 a H-34), 3.2 (P-01, P-02, P-08, P-13) y **10, que es tu especificación**. Reglas del usuario: el script no hace commit ni sustituye nada hasta que el usuario lo confirme; ajustar el mapeo y subir `schema_version` es decisión humana y el script solo avisa; en macOS, solo lo que no necesita Rust en el Mac (A-01 no está concedida).
> Preflight: raíz `/Users/user/Developer/crewdeck` con `vendor/mole.lock`; `scripts/build-mole.sh` de R8 acepta `--lock`, `--patches`, `--out`, `--package` y `--build-rev` y sale con 20 si un parche no aplica; los tests de mapeo de R5 leen `CREWDECK_SAMPLES`. Si falta algo de eso, **no edites** sus ficheros: `kanban_comment` con lo que falta y `kanban_block(kind="needs_input")` pidiendo el cambio en R8 o R5. Guarda en tu scratch `shasum -a 256` de todo `vendor/` y de `contracts/samples/` (sin `candidates/`).
> 1. Escribe `scripts/update-mole.sh` (bash, `set -euo pipefail`; solo git, docker, jq, curl y sha256sum/shasum) con los subcomandos, pasos, rutas y códigos de salida de la sección 10, y sus piezas en `scripts/update-mole/` (listas de comandos de muestras por SO tomadas de R1 y R2, diff de esquema con jq, prueba de no escalada sobre el paquete desempaquetado). El paso 2 llama a `build-mole.sh … --package --out <candidato>/dist`; el paquete candidato queda en `<candidato>/dist/core/<so>/` sin firmar (la firma real es humana, D-17). Fuera de `accept`, nada escribe fuera de `target/update-mole/**` y carpetas nuevas de `contracts/samples/candidates/**`.
> 2. Pruebas, con la salida guardada:
>    a. `check`: lista tags y puntas de las dos ramas; los `shasum` del preflight no cambian.
>    b. Ciclo Linux completo: `scripts/update-mole.sh linux <ref>` con el tag `V*-linux` más nuevo que `V0.8.0-linux` si ya existe; si no (H-29, H-42), con la punta de `linux`. Matriz Debian arm64 y Arch x86_64; si Arch falla por la emulación, anótalo y repite con `--quick`. El `REPORT.md` tiene que ser real: versiones, Go usado, parches aplicados y regenerados, **paquete generado (nombre, versión `<mole>-g<commit7>-cd1` o `<mole>-cd<N>`, `sha256`)**, diff de esquema, vigilancia (si el rango incluye `707eac0a`, debe salir por `cmd/analyze/json.go`, H-30), tests de mapeo, no escalada con y sin `MOLE_NO_SUDO`, `mo update` y `mo update --nightly` inertes, veredicto y código.
>    b2. Si existe el binario musl de R21 (`target/musl/aarch64-unknown-linux-musl/release/crewdeck`), paso 6b del ciclo: en Docker como no root, `crewdeck core update --from <candidato>/dist/core/linux/` sobre una instalación de `V0.8.0-linux` y `crewdeck doctor` con salida 0. Si no existe, el informe dice `pendiente (R21)` y no cuenta como fallo.
>    c. Conflicto forzado: copia `vendor/patches/linux/` a tu scratch, cambia una línea de contexto de `0001-no-sudo.patch` para que no aplique y ejecuta `scripts/update-mole.sh linux <ref> --patches <copia>`: tiene que salir con 20, nombrar `0001-no-sudo.patch`, dejar el informe parcial y no escribir fuera de `target/update-mole/**`.
>    d. `accept` **solo en una copia del repo** (`cp -R` a tu scratch, `--yes`): copia lock y parches; rechaza los veredictos 20, 30, 40 y 50; rechaza una ref sin tag si no se pasa `--allow-untagged`.
>    e. macOS sin Rust en el Mac: `scripts/update-mole.sh macos V1.75.0` (misma versión: el diff de esquema tiene que salir vacío) hasta compilar los binarios Go darwin en Docker y generar el paquete macOS, tomar muestras en el Mac con el `mo` del paquete desempaquetado (solo `--dry-run`, `--json` de lectura y `--list`, con `MO_NO_OPLOG=1`), diff, vigilancia y tests de mapeo en Docker. Los pasos que ejecutan `crewdeck` en el Mac salen como `pendiente (A-01)` y no cuentan como fallo.
>    f. Al final, los `shasum` de `vendor/` y de las muestras vigentes son idénticos a los del preflight.
> 3. `docs/update-mole.md` con el texto de la sección 10, ajustado a lo que el script hace de verdad (opciones, códigos, rutas), incluida la subsección «Publicar» (pasos humanos, D-16, D-17, A-05, A-06, A-09). Si cambias algo respecto a la sección 10, dilo en la entrega.
> Prohibido: editar `scripts/build-mole.sh`, `install.sh`, `vendor/**`, `core/**`, `cli/**` o las muestras vigentes; ejecutar `mo update` salvo dentro de Docker para comprobar que está inerte; `accept` en el repo real; generar o usar claves de firma reales; publicar nada; commits; recortar nada; `-y` o `--noconfirm` en gestores de paquetes.
> Cierra con `kanban_complete` adjuntando el `REPORT.md` de (b), la salida de (b2) o su `pendiente`, las transcripciones de (c) y (d), el informe de (e) y los dos `shasum`.

### 8.3 Ficha de R21 (fase B, ola B2, en paralelo con R20)

**R21 · programador-p · `crewdeck core status|update|rollback`, `crewdeck doctor` e `install.sh`** (tras R5 y R8)
> Proyecto Crewdeck en `/Users/user/Developer/crewdeck`: CLI Rust que ejecuta un Mole parcheado. Mole llega a cada máquina como paquete ya compilado por SO y arquitectura, con `manifest.json`; tú escribes el lado que lo instala, actualiza, revierte y diagnostica. Plan: `~/notes/journal/Personal/Apps/Ayudantes (app Mac)/Planes/2026-11-30-crewdeck-plan-ejecutable-v4.md`, **sección 12 (tu especificación)**, C-17, C-19, C-20, P-08, P-10, P-14 a P-17, y `contracts/v1.md` + `contracts/core-package.md` del repo (mandan sobre el plan si difieren). Reglas del usuario: nunca sudo; nunca compilar en la máquina de destino; nunca `mo update` ni la release oficial de Mole; si la prueba del Mole nuevo falla, no cambia nada; siempre se conserva la versión anterior; Crewdeck no guarda ni pide contraseñas ni tokens.
> Preflight: existen `core/src/pkg/mod.rs` y `core/src/doctor.rs` con las firmas de 12.8 y 12.9 (R4); R5 expone `backend::mole::{mole_command, status_json, analyze_json}` y `backend::nosudo::ensure`; `scripts/build-mole.sh linux --package` (R8) genera `dist/core/linux/` válido según `contracts/core-package.md`. Si falta algo, **no edites** sus ficheros: `kanban_comment` y `kanban_block(kind="needs_input")` pidiendo el cambio a R4, R5 u R8.
> 1. `core/src/pkg/`: `source.rs` (P-17, 12.4, 12.5: carpeta, `file://`, `https://`, `http://` solo a loopback, `github:` por la API de releases con `CREWDECK_GITHUB_API` para tests; token solo de `CREWDECK_GITHUB_TOKEN` o de `~/.config/crewdeck/github-token` con permisos 600, enviado solo a la máquina de la API y nunca tras una redirección a otra; nunca en logs ni en `--json`), `verify.rs` (12.6: firma minisign del `SHA256SUMS` si el binario lleva clave pública, embebida con `option_env!("CREWDECK_CORE_PUBKEY")`; SHA256 de cada pieza antes de interpretarla), `manifest.rs` (12.3, compatibilidad), `install.rs` (12.8: bloqueo con `flock` en `<datos>/.core.lock`, descarga a `.staging/`, extracción segura, SHA256 por fichero, prueba de humo, `rename` de `previous` y luego de `current`, limpieza), `rollback.rs`, `status.rs`. `core/src/doctor.rs` (12.9) reutilizando esas funciones y las de R5; nada de lógica repetida.
> 2. Dependencias en `core/Cargo.toml`: `ureq` (TLS `rustls`, raíces embebidas), `sha2`, `flate2`, `tar`, `minisign-verify`; en `[dev-dependencies]` `minisign` para firmar en tests. Fija versiones y comprueba que el binario musl sigue estático (`file`/`ldd`).
> 3. `install.sh` (C-17 v4): POSIX `sh`, se niega a correr como root, detecta SO y arquitectura, toma `crewdeck-<ver>-<os>-<arch>.tar.gz` de `--from <carpeta|URL>` (o del origen por defecto de `scripts/release.env` si existe), comprueba su SHA256 con `sha256sum` o `shasum -a 256` contra el `SHA256SUMS` del origen, lo instala en `~/.local/bin/crewdeck` (temporal + `mv`), ejecuta `crewdeck core update --from <origen>/core/<so>/` y termina con `crewdeck doctor`. Alias `crd` y `--uninstall`/`--purge-config` según C-17 y C-04. Nunca sudo.
> 4. Pruebas: tests de unidad en `core/tests/pkg_*.rs` y `core/tests/doctor_*.rs` con fixtures en `core/tests/fixtures/pkg/` (clave minisign de prueba sin contraseña, marcada como tal); y los **12 escenarios de 12.10** en `tests/docker/core/run.sh` sobre Debian arm64, como usuario no root con sudo NOPASSWD y registrador, `/tmp/sudo.calls` vacío al final. El «paquete nuevo» lo construyes con `scripts/build-mole.sh linux --lock <lock en tu scratch con ref linux y commit 572704022a37eb99f3aea809400ec5cf566c6eec> --package --out <scratch>` (versión `0.8.0-g5727040-cd1`); los paquetes rotos de los escenarios se derivan de los buenos en tu scratch, recalculando hashes y firmando con la clave de prueba cuando el escenario lo requiera.
> 5. macOS: sin A-01 no hay binario macOS; `cargo check --target aarch64-apple-darwin` en Docker y los escenarios quedan `pendiente (A-01)`.
> Prohibido: sudo; `mo update`; descargar de GitHub real o de cualquier máquina que no sea `127.0.0.1`/`localhost`; claves reales; tocar `~/.local/share/crewdeck` o `~/.local/bin` del Mac; editar `core/src/backend/**`, `cli/**`, `scripts/**`, `vendor/**`, `Cargo.toml` raíz o `contracts/**`; commits.
> Cierra con `kanban_complete` adjuntando la salida de `cargo test`, la transcripción de `tests/docker/core/run.sh` (un bloque por escenario con código de salida, JSON y `ls -l` de `current`/`previous` antes y después) y el `file` del binario musl.

---

## 9. Riesgos

| Riesgo | Mitigación |
|---|---|
| Mole escala en silencio con una sesión sudo abierta o NOPASSWD (H-13). | P-08 en dos capas y prueba con NOPASSWD en R2 y R9. |
| En macOS, alguna llamada a sudo usa ruta absoluta y se salta el `PATH`. | Auditoría de R1; si aparece, parche `MOLE_NO_SUDO` en `main` decidido con datos. |
| Mole Linux es una versión temprana y cambia rápido (9 releases en noviembre de 2026, H-33). | Tags fijados (P-01), parches cortos (P-02) y **P-13/R20**: `update-mole.sh check` antes de cada versión de Crewdeck; el ciclo marca parches rotos (20), esquema roto (10/40), commits en productores de datos y líneas nuevas de `sudo`. Sin tarea programada: la cadencia la decide el usuario. |
| Un cambio de upstream altera el significado de un campo sin cambiar su nombre ni su tipo (H-30). | Lista de vigilancia del informe (commits que tocan productores de JSON y de texto) y filas del ledger; la decisión de aceptar es humana. |
| Elegir un tag equivocado: Windows con la misma escala que macOS, tags anotados y ligeros (H-28). | Expresiones exactas por SO, tag pelado a su commit y comprobación de que el commit está en la rama del SO. |
| Upstream quita o mueve la guarda que deja `mo update` inerte (H-22, H-34), y `mo update` reemplazaría el Mole parcheado. | El paso 5 del ciclo comprueba la guarda (código 50 si falta) y R9 prueba `mo update` y `--nightly` inertes. Si desaparece, hace falta un parche propio que la restaure antes de aceptar. |
| `accept` se ejecuta sin que el usuario lo haya confirmado. | `accept` pide confirmación con TTY; `--yes` solo en copias de prueba; R19 lo revisa; ninguna tarjeta lo ejecuta en el repo real sin confirmación escrita del usuario. |
| El alias `crd` choca con otra herramienta en la máquina del usuario. | Opcional y desactivado por defecto; el instalador no lo crea si `crd` ya existe en el `PATH` (C-17). |
| El texto de `clean`/`optimize` cambia entre versiones y rompe el parseo. | D-05: preferencia por un emisor JSON en el fork; mientras, tests de mapeo sobre muestras fijadas. |
| Lista negra compartida con un Mole oficial instalado aparte. | Documentado (H-23); el instalador solo añade líneas comentadas con `# crewdeck`, y `--uninstall` las quita. |
| `archlinux:latest` emulado en arm64 es lento o falla. | Debian arm64 es la verificación obligatoria; Arch se intenta y, si falla por la emulación, se anota. |
| Sin A-01, la parte macOS de R5, R9, R20 y R21 queda pendiente. | Se dice en cada entrega; R9 no cierra la parte macOS sin A-01; R20 y R21 marcan esos pasos `pendiente (A-01)`. R8 sí cubre el paquete macOS sin Rust. |
| Cobertura ≥ 98 % inalcanzable en `~/Library`. | Igual que v1 (R17 propone, no baja el umbral). |
| **Cadena de suministro:** una release comprometida (cuenta o token de GitHub robados, asset sustituido) instala en el Mac y el mini PC un Mole que hace lo que quiera con los permisos del usuario. El `SHA256SUMS` viene del mismo sitio y no protege por sí solo. | D-17: firma minisign del `SHA256SUMS` con clave solo en el Mac y con contraseña; clave pública embebida en `crewdeck`, firma obligatoria si la lleva. Releases inmutables activadas en el repo (H-39). Verificación de cada pieza antes de interpretarla; prueba de humo con sudo bloqueado; nunca root (P-10), así que el daño se limita a la cuenta del usuario. `core status` y `doctor` muestran versión, commit y parches para detectar algo raro. |
| **Primera instalación sin ancla de confianza:** `install.sh` en shell solo comprueba SHA256 (no lleva verificador minisign). | Instalar desde una carpeta copiada del Mac (`scp` + `--from`) o desde el repo propio; a partir de ahí `crewdeck` lleva la clave pública y verifica todo lo demás. Documentado en `docs/update-mole.md`. |
| **Credenciales en el mini PC** (si el repo es privado, D-16): un token filtrado da lectura del repo; uno con más permisos daría escritura y permitiría publicar una release falsa. | Recomendación: repo público, sin token. Si privado: token de grano fino, solo «Contents: read», solo ese repo, caducidad ≤ 1 año; en `CREWDECK_GITHUB_TOKEN` o en un fichero 600 que `crewdeck` se niega a leer con permisos más abiertos; solo se envía a la máquina de la API y no tras redirecciones; nunca aparece en salida, logs ni `doctor` (solo «presente»). La firma (D-17) evita que un token de escritura robado baste para colar un paquete. |
| **`mo update` en macOS sobrescribe el árbol de Crewdeck** si alguien lo lanza a mano desde `current` (H-36). | P-18 (guarda en `main`), `mo` fuera del `PATH` (C-17), `doctor` comprueba la guarda y el SHA256 de cada fichero del árbol instalado. |
| Una actualización a medias (corte de luz, disco lleno) deja `current` apuntando a un árbol incompleto. | Todo se prepara en `.staging/` y se mueve con `rename` en el mismo sistema de ficheros; `current` y `previous` se cambian con enlace temporal + `rename`; bloqueo `flock` contra dos actualizaciones a la vez; restos de `.staging/` se borran al siguiente arranque de `core`. |
| Un paquete nuevo pide un contrato que este `crewdeck` no conoce, o un `crewdeck` nuevo ya no entiende el Mole de `previous`. | `schema_compat` y `min_crewdeck` en el `manifest` (12.3): `update` se niega con «actualiza crewdeck»; `rollback` comprueba lo mismo y la prueba de humo antes de cambiar, y si no pasa no cambia nada. |
| Límite de 60 peticiones por hora de la API de GitHub sin token (H-38). | `core status` hace como mucho 2 peticiones; un 403 por límite sale como `core_source_unavailable` con el motivo y la hora de reinicio; `--offline` para no consultar. |

## 10. Cómo actualizar Mole (texto para `docs/update-mole.md`)

> R20 copia esta sección a `docs/update-mole.md` y la ajusta a lo que el script hace de verdad. Es el lado de **desarrollo** (en el Mac, con Docker): preparar, aceptar, empaquetar y publicar. El lado de **cada máquina** (`crewdeck core update`) está en la sección 12.

### Cuándo y cuándo no

- Antes de cada versión de Crewdeck, o cuando quieras traer arreglos de Mole. `scripts/update-mole.sh check` dice si hay algo nuevo; solo lee y tarda segundos.
- **Nunca con `mo update`** (tampoco `--nightly`). El Mole de Crewdeck lleva parches (el bloqueo de sudo, la guarda de P-18 y el recorte que se marque) y vive en `~/.local/share/crewdeck/mole-<ver>/`. En Linux `mo update` se niega a actuar fuera de `~/.local/share/mole` (H-22, H-34); en macOS no se negaría (H-36) y lo impide el parche de P-18. Es a propósito: si actuara, pondría el Mole oficial sin el bloqueo de sudo.
- Quien usa Crewdeck recibe el Mole nuevo con **`crewdeck core update`** en cada máquina, cuando el paquete esté publicado (origen por defecto, D-15) o copiado a mano (`--from <carpeta>`). Nunca compila en la máquina de destino.
- No hay tarea programada. Si algún día se quiere un aviso periódico, sería una tarea aparte con su autorización.

### Comandos

```
scripts/update-mole.sh check                                        # tags y puntas nuevos de main y linux; no cambia nada
scripts/update-mole.sh linux [<ref>] [--quick] [--patches <dir>]    # sin ref: último V*-linux
scripts/update-mole.sh macos [<ref>] [--patches <dir>]              # sin ref: último V* de main (sin -linux ni -windows)
scripts/update-mole.sh accept <linux|macos> <ref> [--allow-untagged] [--yes]
```

- `<ref>`: tag, rama (`linux`, `main`) o commit.
- `--quick`: solo Debian arm64 (sin Arch emulado).
- `--patches <dir>`: otra serie de parches, para reintentar después de resolver un conflicto.
- `--yes`: solo para pruebas en una copia del repo; en el repo real, `accept` pregunta.

### `check`

`git ls-remote` del `upstream` de `vendor/mole.lock`. Filtra tags con expresiones exactas (macOS `^V[0-9]+\.[0-9]+\.[0-9]+$`, Linux `^V[0-9]+\.[0-9]+\.[0-9]+-linux$`; los `-windows` se ignoran), ordena por versión y muestra por SO: versión fijada, tags más nuevos, punta de la rama y si coincide con un tag. Para Linux añade las filas nuevas de la tabla «Releases» de `docs/ledger.md` de la rama `linux`. No escribe nada. Sale con 0 si no hay nada nuevo y con 10 si lo hay.

### `linux` y `macos`: el ciclo

Todo va a `target/update-mole/<so>-<ref7>/` (si ya existe, para y pide borrarlo a mano) y las muestras a `contracts/samples/candidates/<so>-<versión>+<commit7>/`. Nada más se toca.

| # | Paso | Detalle | Si falla |
|---|---|---|---|
| 1 | Resolver la versión | Ref → commit, pelando tags anotados (`^{commit}`); el commit tiene que pertenecer a la rama del SO (`git merge-base --is-ancestor` en un clon parcial `--filter=blob:none`). Si es el mismo commit del lock, lo dice y sigue (sirve para probar el procedimiento). Escribe `mole.lock.new`: igual que el vigente salvo `ref` y `commit` de ese SO. | 2 |
| 2 | Parches, compilación y paquete | `scripts/build-mole.sh <so> --lock mole.lock.new --patches <vendor/patches/<so> o --patches> --out dist/ --package --build-rev <N>` (R8): clona el commit, verifica el hash, aplica con `git am --3way`, compila los binarios Go en Docker con la imagen que pide el `go.mod` del commit y deja el **paquete candidato** en `dist/core/<so>/` (12.2). `<N>` = 1 si cambia la versión de Mole; si es la misma versión con parches distintos, el siguiente al vigente. Después `sha256sum -c SHA256SUMS`, y regenera la serie con `git format-patch <commit>..HEAD` en `patches.new/`, indicando si cambió solo el contexto o también el contenido. Sin firma: la firma real es humana (D-17). | 20 si un parche no aplica (nombra el parche y el clon); 30 si falla la compilación, el empaquetado o los checksums |
| 3 | Muestras nuevas | Misma estructura y misma lista de comandos que las vigentes (`scripts/update-mole/samples.<so>.txt`, tomada de R1 y R2). Solo lecturas y `--dry-run`, `MO_NO_OPLOG=1`, `timeout 300`, sin TTY (`</dev/null`) y con TTY (`script`), usuario no root. Linux en Docker (Debian arm64 y Arch x86_64, o solo Debian con `--quick`); macOS en el Mac, solo `--dry-run`, `--json` de lectura y `--list`. | 30 |
| 4 | Diff de esquema | Por cada JSON, el conjunto `ruta → tipo` con jq (índices de lista como `[]`), vigente frente a candidato. Campo quitado o tipo cambiado: **AVISO de mapeo roto**. Campo nuevo, o `null` frente a otro tipo: informativo. Salidas de texto (`clean` y `optimize` mientras D-05 no dé JSON): etiquetas de línea normalizadas (sin cifras ni tamaños) y etiquetas privilegiadas de C-16; una etiqueta que desaparece es AVISO. | 10 (aviso) |
| 5 | Vigilancia | `git log --oneline <viejo>..<nuevo>` limitado a los productores de datos (Linux: `cmd/status/`, `cmd/analyze/`, `bin/clean.sh`, `bin/uninstall.sh`, `lib/optimize/`, `lib/core/common.sh`, `bin/update.sh`; macOS: las rutas equivalentes que fije R1, más `lib/core/sudo.sh`). Diff de las líneas de `lib/` y `bin/` que mencionan `sudo` (línea nueva: AVISO, revisar P-08). La guarda `mole_runs_installed_tree` sigue antes de cualquier acción en `bin/update.sh` (Linux); en macOS, el parche `0001-no-self-update.patch` sigue aplicando y su guarda queda antes de cualquier red o escritura en `update_mole` (P-18). Linux: filas nuevas del ledger. Cubre los cambios de significado que el diff de campos no ve (H-30). | 10 (aviso); 50 si falta la guarda |
| 6 | Tests | Mapeo: `CREWDECK_SAMPLES=<candidatas> cargo test -p crewdeck-core mole_` en Docker (`rust:1-bookworm`). No escalada (Linux, Docker Debian): el paquete candidato desempaquetado en el `$HOME` de un usuario no root, con sudo NOPASSWD y registrador; `MOLE_NO_SUDO=1` y el `sudo` falso de P-08 en el `PATH`; `mo clean` real y `mo uninstall --yes <paquete apt>` dejan `/tmp/sudo.calls` vacío. Además, la misma ejecución de `mo` sin `MOLE_NO_SUDO` ni `sudo` falso sí deja llamadas registradas (el parche sigue mordiendo). `mo update` y `mo update --nightly` inertes desde ese árbol. **6b:** si existe el binario musl de `crewdeck`, `crewdeck core update --from dist/core/linux/` sobre una instalación del paquete vigente y `crewdeck doctor` con 0 (reutiliza la prueba de humo de 12.8; sin binario, `pendiente`). macOS: mapeo en Docker; `--dry-run` con el `sudo` falso de P-08 delante, comparado con la auditoría de R1 (un prompt de contraseña es fallo); lo que ejecuta `crewdeck` en el Mac sale `pendiente (A-01)` si no hay `cargo`. | 40 mapeo; 50 escalada; 30 si 6b falla por el paquete |
| 7 | Informe | `REPORT.md` y resumen por pantalla: versión anterior y nueva (`0.8.0+5727040` si no hay tag, H-31; paquete `0.8.0-g5727040-cd1`), Go usado, parches aplicados y si cambiaron, paquete generado con su `sha256`, `SHA256SUMS`, muestras generadas, avisos de esquema y de vigilancia, tests, veredicto y siguiente paso. Guarda el código en `RESULT`. Sin commit y sin tocar `vendor/`. | n/a |

**Veredicto y código de salida** (manda el peor):

| Código | Veredicto | Qué significa |
|---|---|---|
| 0 | LISTO | Sin avisos; tests y no escalada pasan. Se puede aceptar. |
| 10 | REVISAR | Todo pasa pero hay avisos (esquema, vigilancia, `sudo` nuevo, ledger). Decide una persona. |
| 20 | PARCHE | Un parche no aplica. |
| 30 | COMPILACIÓN | Falla la compilación, los checksums o la toma de muestras. |
| 40 | MAPEO | Los tests de mapeo fallan con las muestras nuevas. |
| 50 | SUDO | Se registró una llamada a sudo o falta la guarda de `mo update`. No se acepta nunca así. |
| 2 | USO | Ref inválida o fuera de su rama, carpeta ya existente, Docker no disponible. |

### Aceptar (solo con confirmación del usuario)

`accept <so> <ref>` lee `RESULT` del candidato; rechaza 20, 30, 40 y 50; con 10 vuelve a enseñar los avisos; rechaza una ref sin tag salvo `--allow-untagged` (P-01: se fijan releases); pide que se escriba la versión para confirmar. Copia `mole.lock.new` a `vendor/mole.lock` y `patches.new/` a `vendor/patches/<so>/`. No toca muestras, código ni Git.

Después, a mano o en una tarjeta de `programador-p`:
1. Promover las muestras: sustituir `contracts/samples/<so>/…` por las candidatas (o conservar las dos mientras se ajusta el mapeo).
2. Si hubo AVISO de esquema o código 40: ajustar `core/src/backend/mole_map/` y sus tests.
3. Si cambia el contrato publicado: subir `schema_version` y actualizar `contracts/v1.md`. Lo decide el usuario. Si el Mole nuevo solo funciona con el mapeo nuevo, el paquete se genera con `min_crewdeck` = la versión de Crewdeck que trae ese mapeo (12.3).
4. `scripts/build-mole.sh <so> --package --out dist/`, tests, y con A-04 un commit semántico (`chore(mole): linux 0.8.0 → 0.9.0`).
5. Llevar el paquete a las máquinas: publicarlo (siguiente apartado) o copiar `dist/` y ejecutar en cada máquina `crewdeck core update --from <carpeta>/core/<so>/`.

### Publicar (humano; requiere A-05, A-06 y A-09)

Ninguna tarjeta publica. Pasos del usuario en el Mac:
1. Una sola vez, si se acepta D-17: `docker run --rm -it -v ~/.config/crewdeck-release:/k debian:bookworm sh -c 'apt-get update -qq && apt-get install -y -qq minisign && minisign -G -p /k/minisign.pub -s /k/minisign.key'` (pide la contraseña, que solo conoce el usuario); `chmod 600 ~/.config/crewdeck-release/minisign.key`; copiar `minisign.pub` a `keys/crewdeck-core.pub` del repo y guardar copia de la clave secreta fuera del Mac. Las builds siguientes de `crewdeck` la embeben y exigen firma.
2. `scripts/build-mole.sh <so> --package --sign ~/.config/crewdeck-release/minisign.key --out dist/` (pide la contraseña en el contenedor; Crewdeck no la ve ni la guarda).
3. Crear en GitHub la release `core-<so>-<ver>` (p. ej. `core-linux-0.9.0-cd1`), título «Crewdeck core: Mole <ver> modificado para Crewdeck», y subir **todo** `dist/core/<so>/`: paquetes, `manifest`, `mole-<ver>-src.tar.gz`, `index.json`, `SHA256SUMS` y `SHA256SUMS.minisig`. Con la web de GitHub o con `gh` en un contenedor; nunca con un token guardado en el repo.
4. Activar una vez las releases inmutables del repo (H-39).
5. En cada máquina: `crewdeck core status` (dice si hay versión nueva) y `crewdeck core update`.

Primera instalación del mini PC: copiar `dist/` desde el Mac (`scp -r dist minipc:`) y ejecutar `./dist/install.sh --from ./dist`. Así la primera copia de `crewdeck` (que lleva la clave pública) llega por un canal que controla el usuario (riesgo «primera instalación», sección 9).

### Si un parche no aplica (código 20)

1. El informe nombra el parche y el clon donde quedó el `git am` a medias.
2. En el clon de trabajo (`~/Developer/Mole-linux` o `~/Developer/Mole`): `git fetch --tags origin`, `git switch -c crewdeck-<versión> <commit>`, `git am --3way <repo>/vendor/patches/<so>/*.patch`, resolver y `git am --continue`.
3. `git format-patch <commit>..HEAD -o <dir>`, borrar el candidato anterior y reintentar con `scripts/update-mole.sh <so> <ref> --patches <dir>`.
4. Si upstream ya resolvió lo que hacía un parche, quitarlo es decisión humana y se anota en el informe.

### Qué hace el script y qué decide una persona

| Automático (script) | Humano |
|---|---|
| Buscar versiones, resolver y verificar el commit | Decidir si se actualiza y a qué versión |
| Aplicar parches (`--3way`), compilar, empaquetar, checksums | Resolver conflictos de parches |
| Regenerar muestras en carpeta nueva | Promover muestras a vigentes |
| Diff de esquema, vigilancia, `sudo`, ledger, guardas de `mo update` | Ajustar el mapeo; subir `schema_version` |
| Tests de mapeo y de no escalada (y `core update` si hay binario) | Confirmar `accept` |
| Informe y veredicto | Commit (A-04), firma (D-17), publicación (A-05, A-06, A-09) y `crewdeck core update` en cada máquina |

## 11. Después de la fase B (sin tarjeta; se detalla cuando toque)

- **Origen por defecto real (D-15):** cuando A-05, A-06 y A-09 estén concedidas y haya una release `core-<so>-<ver>` publicada, una prueba contra GitHub real (puede ir en R9 si coincide en el tiempo; si no, una tarjeta corta de `tester-p`). Hasta entonces, `pendiente`.
- **Publicación automatizada** (subir assets desde un script): fuera de la v1. Hoy son pasos humanos (sección 10, «Publicar»); se automatizan solo si el usuario lo pide y con su autorización, nunca con un token guardado en el repo.
- **Actualizar `crewdeck` a sí mismo:** fuera de la v1 (12.1). Se reinstala con `install.sh`.
- **App de macOS (fase C):** usará el mismo `<datos>/current` y `crewdeck core`; lo fija R10 al desbloquearse.

## 12. `crewdeck core` y `crewdeck doctor` (especificación de R21; R4 copia 12.2 a 12.4 a `contracts/core-package.md` y 12.8 a 12.9 a `contracts/v1.md`)

### 12.1 Qué es y qué no

- **Es** el único camino por el que Mole entra en una máquina: primera instalación (`install.sh` lo llama) y actualizaciones. Trabaja en `<datos>` (`$XDG_DATA_HOME/crewdeck` o `~/.local/share/crewdeck`), igual en macOS y Linux.
- **No** compila, **no** usa sudo, **no** usa `mo update` ni releases oficiales de Mole, **no** se actualiza a sí mismo (actualizar `crewdeck` es volver a ejecutar `install.sh`; queda fuera de la v1), **no** pide ni guarda contraseñas ni tokens.
- Sin red salvo `core update`, `core status` (con `--offline` no consulta) y `doctor --online`.

### 12.2 Formato de paquete y carpeta de origen (`format: 1`)

Versión de paquete `<ver>`: `<mole_version>-cd<N>` para un tag de Mole (`0.8.0-cd1`), `<mole_version>-g<commit7>-cd<N>` para un commit sin tag (`0.8.0-g5727040-cd1`, solo pruebas o con `--allow-untagged`). `N` (`--build-rev`) sube cuando cambian los parches o el recorte sin cambiar Mole. Sin `+` en nombres (las URL de assets lo complican).

Una **ubicación de origen** contiene una sola versión para un SO, con todas sus arquitecturas. `build-mole.sh <so> --package --out <out>` la deja en `<out>/core/<so>/`:

```
core/linux/
  mole-0.8.0-cd1-linux-aarch64.tar.gz        # árbol de Mole para esa arquitectura
  mole-0.8.0-cd1-linux-aarch64.manifest.json
  mole-0.8.0-cd1-linux-x86_64.tar.gz
  mole-0.8.0-cd1-linux-x86_64.manifest.json
  mole-0.8.0-cd1-src.tar.gz                   # fuente correspondiente (12.7)
  index.json                                  # qué hay en esta ubicación (12.4)
  SHA256SUMS                                  # sha256 de todo lo anterior, formato sha256sum
  SHA256SUMS.minisig                          # solo con --sign (12.6)
```

macOS: `core/macos/` con `…-macos-aarch64.*` (el Mac es arm64; `x86_64` solo si alguien lo pide). Arquitecturas con los nombres de Rust (`std::env::consts::ARCH`): `aarch64`, `x86_64`; SO: `linux`, `macos`.

Archivo `.tar.gz`: una carpeta raíz `mole-<ver>-<os>-<arch>/`; solo ficheros regulares y directorios (sin enlaces, dispositivos ni rutas absolutas o con `..`), permisos `644` o `755`, dueño `0:0` numérico. Contenido Linux: lo que empaqueta `build-release.sh` (H-20). Contenido macOS: el árbol mínimo que fije R1 (H-37). En los dos, además, `LICENSE` de Mole y `CREWDECK-NOTICE.md` (12.7).

Carpeta `dist/` completa (la que usa `install.sh --from`): `install.sh` (copia), `crewdeck-<crdver>-<os>-<arch>.tar.gz` (binario `crewdeck` + `LICENSE` de Crewdeck), `SHA256SUMS` de esos binarios, y `core/linux/` + `core/macos/`.

### 12.3 `manifest.json`

```json
{
  "format": 1,
  "name": "mole",
  "version": "0.8.0-cd1",
  "os": "linux",
  "arch": "aarch64",
  "mole": {
    "upstream": "https://github.com/tw93/Mole",
    "version": "0.8.0",
    "ref": "V0.8.0-linux",
    "commit": "ad94984393f328100a1f9ba7dcb0d1dcdcd44782",
    "tagged": true
  },
  "build_rev": 1,
  "patches": [
    { "name": "0001-no-sudo.patch", "sha256": "…" }
  ],
  "schema_compat": { "min": 1, "max": null },
  "min_crewdeck": "0.1.0",
  "archive": { "name": "mole-0.8.0-cd1-linux-aarch64.tar.gz", "sha256": "…", "size": 4180000 },
  "root": "mole-0.8.0-cd1-linux-aarch64",
  "entrypoint": "mo",
  "files": [
    { "path": "mo", "sha256": "…", "mode": "755" },
    { "path": "bin/status-go", "sha256": "…", "mode": "755" }
  ],
  "source": { "name": "mole-0.8.0-cd1-src.tar.gz", "sha256": "…" },
  "license": "GPL-3.0",
  "built_with": {
    "go": "go1.26.10",
    "image": "golang:1.26.10-bookworm@sha256:…",
    "script": "scripts/build-mole.sh",
    "crewdeck_commit": null
  },
  "built_at": "2026-12-01T10:00:00Z"
}
```

Reglas: `files` lista **todos** los ficheros del árbol con ruta relativa a `root` (sin `.crewdeck-manifest.json`, que añade `crewdeck` al instalar). `schema_compat.min` = `SCHEMA_VERSION` del repo al empaquetar (`grep` de `core/src/contract.rs`); `max` = `null` salvo que una persona sepa que el paquete no vale para contratos posteriores. `min_crewdeck` = versión del workspace al empaquetar (el mapeo con el que se probó). `crewdeck_commit` = `null` sin A-04. Un campo desconocido se ignora; un `format` distinto de 1 se rechaza con `core_incompatible`.

### 12.4 `index.json` y orígenes

```json
{ "format": 1, "os": "linux", "version": "0.8.0-cd1",
  "packages": [ { "arch": "aarch64", "manifest": "mole-0.8.0-cd1-linux-aarch64.manifest.json" },
                { "arch": "x86_64",  "manifest": "mole-0.8.0-cd1-linux-x86_64.manifest.json" } ] }
```

Orden de origen (P-17): `--from` > `core_source` de `config.toml` > origen por defecto compilado. Formas:

| Forma | Ejemplo | Cómo se lee |
|---|---|---|
| Carpeta o `file://` | `/media/usb/dist/core/linux/` | `index.json`, `SHA256SUMS` y piezas desde disco |
| `https://` | `https://ejemplo/crewdeck/core/linux/` | Igual por HTTP; `http://` solo hacia `localhost`, `127.0.0.1` o `[::1]` |
| `github:<dueño>/<repo>` | `github:<usuario>/crewdeck` | `GET <api>/repos/<dueño>/<repo>/releases?per_page=30`; elige la release no borrador con tag `core-<os>-<ver>` más nueva (o la de `--version`); baja sus assets por `GET <api>/repos/…/releases/assets/<id>` con `Accept: application/octet-stream` (H-38). `<api>` = `https://api.github.com` o `CREWDECK_GITHUB_API` |

Orden de versiones: versión de Mole (semver), luego sin tag después de con tag, luego `build_rev`, luego `built_at`. `update` sin `--version` instala la más nueva si es distinta de la instalada; si la del origen es **más antigua**, se niega salvo `--version <ver>` explícito (para volver atrás está `rollback`).

### 12.5 Credenciales y política de secretos (D-16)

- Repo público (recomendado): sin token. Todo funciona.
- Repo privado: token de grano fino, «Contents: read», solo ese repo, caducidad ≤ 1 año. `crewdeck` lo lee **solo** de `CREWDECK_GITHUB_TOKEN` o de `~/.config/crewdeck/github-token` (una línea; dueño el usuario y permisos `600`, si no, error `core_credentials_invalid` sin usarlo). Nunca de `config.toml`, nunca de la línea de órdenes.
- Se envía solo como `Authorization: Bearer` a la máquina de `<api>`; las redirecciones se siguen a mano y, si cambian de máquina, sin la cabecera.
- Nunca se imprime, ni en errores, ni en `--json`, ni en `doctor` (que solo dice `presente` o `ausente` y los permisos). `crewdeck` no pide contraseñas ni tokens de forma interactiva y no escribe el fichero: lo crea el usuario.
- `install.sh` no descarga de repos privados: en ese caso, `--from` con una carpeta copiada.

### 12.6 Verificación y firma (D-17)

Orden, y nada se interpreta antes de verificarlo:
1. Descargar `SHA256SUMS` (y `SHA256SUMS.minisig` si existe).
2. Si el binario lleva clave pública (`option_env!("CREWDECK_CORE_PUBKEY")`, que `build-linux.sh` rellena con `keys/crewdeck-core.pub` si existe): la firma es **obligatoria** y se verifica con `minisign-verify`; sin firma o con firma mala, `core_integrity_failed`. Sin clave embebida: se acepta sin firma y la salida lo dice (`"signature": "unsigned"`); `doctor` lo marca como aviso.
3. `index.json`, `manifest` y archivo: cada uno se descarga, se comprueba contra `SHA256SUMS` y solo entonces se parsea o se abre. `manifest.archive.sha256` y `size` deben coincidir también.
4. Tras extraer, el SHA256 de cada fichero contra `manifest.files`; ficheros de más o de menos = error.

Se descartan como verificación las atestaciones de GitHub (H-39) porque exigen `gh` o Sigstore en el destino y no cubren una release nueva publicada con la cuenta robada; sí se recomienda activar las releases inmutables. La firma solo protege si la clave secreta no está en GitHub ni en el mini PC: vive en el Mac, con contraseña, con copia de seguridad fuera.

### 12.7 GPL-3.0 y marca

- Cada ubicación lleva `mole-<ver>-src.tar.gz`: `git archive` del commit de upstream (sin tocar), `patches/` (la serie aplicada), `mole.lock`, `vendor/` de Go (`go mod vendor`, para compilar sin red), `build-mole.sh` y `BUILD.md` con la imagen y las órdenes exactas. Es la «fuente correspondiente» junto al binario (GPL-3.0 §6); el uso es privado, pero cumplir cuesta un fichero.
- Cada árbol lleva el `LICENSE` de Mole y `CREWDECK-NOTICE.md`: «Este árbol contiene Mole (https://github.com/tw93/Mole, GPL-3.0), commit `<commit>`, modificado por Crewdeck el `<fecha>` con los parches `<lista>`. Fuente correspondiente: `mole-<ver>-src.tar.gz` en la misma release o carpeta. Crewdeck no es un producto del proyecto Mole ni está respaldado por él.» (GPL-3.0 §5 a; `TRADEMARK.md`, H-41).
- Nombre propio Crewdeck en releases, README y app; sin logo de Mole; crédito y enlace a Mole en el README.

### 12.8 `crewdeck core`

Firmas públicas que R4 deja como stub y R21 implementa (en `core/src/pkg/mod.rs`):

```rust
pub struct CoreArgs { pub from: Option<String>, pub version: Option<String>, pub reinstall: bool, pub offline: bool }
pub fn installed(cfg: &Config) -> Result<Option<Installed>, Error>;          // lee current; lo usa --version (C-19)
pub fn status(cfg: &Config, args: &CoreArgs) -> Result<CoreStatus, Error>;
pub fn update(cfg: &Config, args: &CoreArgs) -> Result<CoreUpdate, Error>;
pub fn rollback(cfg: &Config) -> Result<CoreRollback, Error>;
```

**`core update`** (P-14):
0. Root → `run_as_root` (P-10). Bloqueo `flock` en `<datos>/.core.lock`; ocupado → `core_busy`. Borrar restos de `.staging/`.
1. Resolver el origen (12.4) y elegir el paquete de este SO y arquitectura; si no hay → `core_package_not_found`.
2. Verificar (12.6) y comprobar compatibilidad: `format == 1`, `os`/`arch` iguales a los de la máquina, `schema_compat.min <= SCHEMA_VERSION <= max`, `min_crewdeck <= versión de crewdeck`, y que `patches` incluya los obligatorios del SO (Linux `0001-no-sudo.patch`; macOS `0001-no-self-update.patch` si P-18 se adopta). Si no → `core_incompatible` («este paquete necesita crewdeck >= X / contrato N: actualiza crewdeck con install.sh») o `core_integrity_failed` si falta un parche obligatorio.
3. Si la versión ya es la de `current` y no hay `--reinstall` → resultado `already_current`, código 0, nada cambia.
4. Descargar el archivo a `<datos>/.staging/<ver>-<aleatorio>/`, extraer con las reglas de 12.2, comprobar cada fichero, escribir `.crewdeck-manifest.json` y renombrar a `<datos>/mole-<ver>/` (si ya existe, se reutiliza solo si sus hashes coinciden; si no, error de integridad).
5. `backend::nosudo::ensure(<datos>)`.
6. **Prueba de humo** sobre `<datos>/mole-<ver>/mo` (no sobre `current`), con `backend::mole::mole_command` y un directorio de `sudo` **registrador** temporal (escribe sus argumentos y sale con 1): `mo --version` contiene `mole.version`; `status_json` mapea sin error; `analyze_json` sobre una carpeta temporal con 3 ficheros mapea y devuelve 3 entradas; el registrador queda vacío; en Linux, además, la comprobación de `MOLE_NO_SUDO` que fije R2 (`mole_sudo_ready` devuelve distinto de 0 sin llamar a `sudo`); la guarda de `mo update` está en su sitio (Linux `mole_runs_installed_tree` en `bin/update.sh`; macOS P-18). Tiempos máximos de 30 s por orden. Si algo falla → borrar `mole-<ver>/` (es nuevo), `core_smoke_failed` con el paso que falló; `current` y `previous` intactos.
7. Cambio: si había `current`, `previous` ← destino actual de `current` (enlace temporal + `rename`); después `current` ← `mole-<ver>` (enlace temporal + `rename`). Enlaces relativos.
8. Limpieza: borrar los `mole-*` a los que no apunten ni `current` ni `previous`.

**`core rollback`**: sin `previous` → `core_no_previous`. Si no, pasos 2 (compatibilidad, sin red) y 6 (prueba de humo) sobre el árbol de `previous` más la comprobación de hashes de 12.6.4; si falla, nada cambia (`core_smoke_failed` o `core_integrity_failed`); si pasa, intercambio: `previous` ← antiguo `current`, `current` ← antiguo `previous`. Un segundo `rollback` vuelve a la versión de antes.

**`core status`**: lee `current`, `previous` y sus manifiestos; con origen disponible y sin `--offline`, consulta la versión más nueva (máximo 2 peticiones). Sale con 0 aunque el origen no responda (lo informa).

Salidas `--json` (envoltorio común del contrato):

```json
{"schema_version":1,"kind":"core_status","data":{
  "platform":{"os":"linux","arch":"aarch64"},
  "installed":{"version":"0.8.0-cd1","mole_version":"0.8.0","mole_ref":"V0.8.0-linux","mole_commit":"ad94984393f3…",
               "patches":["0001-no-sudo.patch"],"path":"/home/u/.local/share/crewdeck/mole-0.8.0-cd1",
               "signature":"verified","installed_at":"2026-12-01T10:05:00Z"},
  "previous":null,
  "source":{"kind":"github","location":"github:<usuario>/crewdeck","from":"default"},
  "available":{"checked":true,"version":"0.9.0-cd1","newer":true,"compatible":true,"error":null}}}
```

`installed` y `previous` = `null` si no hay; `available.checked = false` con `--offline` o sin origen; `available.error` = tipo de error del origen. `core_update`: `{"result":"updated|already_current|reinstalled","from":<instalado o null>,"to":<instalado>,"signature":"verified|unsigned","smoke":{"version":true,"status_json":true,"analyze_json":true,"sudo_blocked":true,"update_guard":true}}`. `core_rollback`: `{"from":…,"to":…}`.

Errores y códigos (reservados; ningún otro subcomando los usa):

| Código | `error.kind` | Cuándo | Qué cambia |
|---|---|---|---|
| 0 | n/a | Actualizado, ya al día, revertido, `status` siempre que pueda leer | Lo pedido |
| 6 | `core_integrity_failed` | SHA256, tamaño, firma, archivo inseguro, ficheros de más o de menos, parche obligatorio ausente | Nada |
| 6 | `core_incompatible` | `format`, SO o arquitectura distintos, `schema_compat`, `min_crewdeck` | Nada |
| 6 | `core_smoke_failed` | Falla un paso de la prueba de humo (se indica cuál) | Nada |
| 7 | `core_source_unavailable` | Sin origen (ni `--from`, ni `core_source`, ni origen por defecto), red, 404, 403 por límite (con hora de reinicio) | Nada |
| 7 | `core_package_not_found` | No hay paquete para este SO y arquitectura, o no existe la `--version` pedida, o la del origen es más antigua sin `--version` | Nada |
| 7 | `core_no_previous` | `rollback` sin versión anterior | Nada |
| 7 | `core_busy` | Otra operación de `core` en curso | Nada |
| 7 | `core_credentials_invalid` | Fichero de token con permisos abiertos o de otro dueño | Nada |

### 12.9 `crewdeck doctor`

Solo lectura: no repara, no escribe, no descarga salvo `--online`. Firma: `pub fn run(cfg: &Config, online: bool, from: Option<&str>) -> Result<DoctorReport, Error>` en `core/src/doctor.rs`. Cada comprobación llama a funciones que ya existen; ninguna repite lógica.

| `id` | Qué mira | Reutiliza | Resultado |
|---|---|---|---|
| `crewdeck_version` | Versión, `SCHEMA_VERSION`, SO y arquitectura | constantes | `ok` |
| `config` | `config.toml` se lee y es válido (si no existe, valores por defecto) | `config.rs` | `error` si no es válido |
| `data_dir` | `<datos>` del usuario, sin escritura para grupo u otros, sin ficheros de root; restos en `.staging/` | `pkg` | `error` / `warn` por restos |
| `mole_located` | De dónde sale `mo` (C-20) | `backend::mole` | `error` si no hay; `warn` si `CREWDECK_MOLE` o `mole_path` apuntan fuera de `<datos>` (se saltan las comprobaciones de paquete) |
| `core_manifest` | `current` tiene manifiesto; `os`/`arch` coinciden; `mo --version` contiene `mole.version` | `pkg::installed` | `error` |
| `core_integrity` | SHA256 de cada fichero de `current` contra el manifiesto; de más o de menos | `pkg::verify` | `error` |
| `core_patches` | Parches obligatorios presentes | `pkg::manifest` | `error` |
| `core_compat` | Este `crewdeck` dentro de `schema_compat` y `>= min_crewdeck` | `pkg::manifest` | `error` |
| `core_signature` | Paquete instalado verificado con firma o sin ella | manifiesto instalado | `warn` si `unsigned` |
| `core_previous` | Hay `previous` y su integridad | `pkg::verify` | `ok` si no hay (primera instalación); `warn` si está roto |
| `nosudo_shim` | `libexec/nosudo/sudo` existe, es ejecutable y su contenido es el esperado | `backend::nosudo` (solo lectura) | `error` (pista: `crewdeck core update --reinstall`) |
| `nosudo_probe` | `mo --version` y `status --json` con registrador de `sudo`: ninguna llamada; en Linux, la comprobación de `MOLE_NO_SUDO` | la misma función que la prueba de humo | `error` |
| `mo_update_guard` | Guarda de `mo update` presente (Linux H-22; macOS P-18) | la misma función que la prueba de humo | `error` |
| `status_contract` | `status --json` de `current` mapea y valida | `backend::mole::status_json` | `error` |
| `system_deps` | `bash` y utilidades que R1 y R2 listan como necesarias (en Linux, GNU coreutils y las que diga R2) | lista constante en `doctor.rs` sacada de `docs/recon/*.md` | `error` si falta una necesaria |
| `github_token` | Solo si hay token: origen (variable o fichero) y permisos; nunca el valor | `pkg::source` | `error` si permisos abiertos |
| `core_update_available` | Solo con `--online`: versión más nueva en el origen | `pkg::status` | `warn` si hay una más nueva o el origen falla; `skipped` sin `--online` |

Como root no se ejecuta: P-10 devuelve `run_as_root` antes de cualquier subcomando, y ese es el resultado de «no root».

`--json`: `{"schema_version":1,"kind":"doctor","data":{"summary":{"ok":14,"warn":1,"error":0,"skipped":1},"checks":[{"id":"core_integrity","status":"ok","detail":"212 ficheros verificados","hint":null}]}}`. Salida humana: una línea por comprobación con `OK`, `AVISO`, `ERROR` u `OMITIDA`, y la pista al final.

Códigos: **0** todo `ok` u `skipped`; **8** algún `warn` y ningún `error`; **9** algún `error`.

### 12.10 Pruebas obligatorias en Docker (aceptación de R21; R9 las repite sobre el binario final)

Todas en `debian:bookworm` arm64, como usuario no root `u` con `NOPASSWD:ALL` y `/usr/bin/sudo` sustituido por el registrador de la sección 4; orígenes locales en `127.0.0.1` (`python3 -m http.server` para carpetas y `tests/docker/core/ghmock.py`, servidor de la biblioteca estándar de Python que sirve el JSON de releases, responde 302 de `127.0.0.1:8001` a `localhost:8000` para los assets y registra las cabeceras recibidas). Paquetes de prueba generados con `build-mole.sh --package` y derivados en el scratch; clave minisign de prueba. Evidencia por escenario: orden, código de salida, JSON y `readlink current previous` + `ls <datos>` antes y después.

| # | Escenario | Resultado esperado |
|---|---|---|
| 1 | Instalación limpia: `install.sh --from /dist` con el paquete `0.8.0-cd1` (de `V0.8.0-linux`) | `current` → `mole-0.8.0-cd1`, sin `previous`; `crewdeck --version` muestra `Mole 0.8.0 (ad94984)`; `doctor` sale con 0; nada en `~/.local/bin` salvo `crewdeck` |
| 2 | Actualizar a un paquete nuevo: `0.8.0-g5727040-cd1` (punta de `linux`) servido por `http://127.0.0.1:8000/core/linux/` | Código 0, `current` → nuevo, `previous` → `mole-0.8.0-cd1`; `core status --json` lo refleja; `crewdeck status --json` funciona |
| 3 | SHA256 corrupto: un byte del `.tar.gz` cambiado, `SHA256SUMS` sin tocar | 6 `core_integrity_failed`; `current`, `previous` y `mole-*` idénticos; `.staging/` vacío |
| 4 | Firma (binario de prueba con clave pública de prueba): sin `.minisig`; firmado con otra clave; firma buena | 6, 6 y 0 |
| 5 | Contrato incompatible: `schema_compat.min = SCHEMA_VERSION + 1`; aparte, `min_crewdeck` mayor que la versión (hashes y firma recalculados) | 6 `core_incompatible` con el mensaje «actualiza crewdeck»; nada cambia |
| 6 | Falla la prueba de humo: `bin/status-go` sustituido por un script que sale con 1 (hashes coherentes); aparte, paquete compilado **sin** `0001-no-sudo.patch` | 6 `core_smoke_failed` (paso `status_json`); 6 `core_integrity_failed` (parche obligatorio); nada cambia |
| 7 | Archivo inseguro: entradas `../fuera`, ruta absoluta y enlace simbólico | 6 `core_integrity_failed`; nada escrito fuera de `.staging/` |
| 8 | Rollback: tras 2, `core rollback`; otra vez `core rollback`; tras 1, `core rollback`; `previous` alterado y `core rollback` | `current` vuelve a `0.8.0-cd1`; vuelve a `g5727040`; 7 `core_no_previous`; 6 sin cambios |
| 9 | `doctor` sano y roto: tras 2; un fichero de `current` modificado; `libexec/nosudo/sudo` borrado; `config.toml` inválido; `--online` con un paquete más nuevo en el origen | 0; 9 (`core_integrity`); 9 (`nosudo_shim`); 9 (`config`); 8 (`core_update_available`) |
| 10 | GitHub simulado (`CREWDECK_GITHUB_API=http://127.0.0.1:8001`, `--from github:prueba/crewdeck`): dos releases `core-linux-*`; con `CREWDECK_GITHUB_TOKEN`; con `~/.config/crewdeck/github-token` en `644`; respuesta 403 de límite | `status` ve la nueva y `update` la instala; `Authorization` solo en peticiones a `127.0.0.1:8001`, nunca en `localhost:8000` (registro del simulador) y el token no aparece en ninguna salida; 7 `core_credentials_invalid` sin enviar nada; 7 `core_source_unavailable` con la hora de reinicio |
| 11 | Concurrencia y corte: dos `core update` a la vez; `kill -9` durante la descarga y nueva ejecución | Uno sale con 7 `core_busy`; tras el corte `current` intacto y `.staging/` limpio en la siguiente ejecución |
| 12 | Sin root y sin sudo en todo: `/tmp/sudo.calls` tras 1 a 11; `crewdeck core update` como root; `install.sh --uninstall` | Registro vacío; `run_as_root`; `<datos>` y `~/.local/bin/crewdeck` eliminados, `crd` solo si era su enlace |

**macOS sin Rust (A-01 sin conceder):** lo cubre R8 sin `crewdeck`: paquete macOS generado en Docker; en el Mac, desempaquetado en el scratch de la tarjeta, `shasum -a 256 -c` contra el manifiesto, `codesign -dv` de los dos binarios Go (solo lectura: se espera firma ad hoc del enlazador de Go, a confirmar), y `mo --version`, `status --json` y `analyze --json <carpeta de prueba>` con `MO_NO_OPLOG=1` y el `sudo` falso delante; si P-18 se adopta, `grep` de la guarda en `lib/manage/update.sh`. Los escenarios 1 a 12 en macOS quedan `pendiente (A-01)`.

### 12.11 Origen oficial `github:tw93/Mole` y parches en el cliente (U1, P-19)

Desde U1 el origen por defecto en **macOS** es `github:tw93/Mole`: `crewdeck core update` baja la última release oficial de Mole y le aplica **en esa máquina** la serie de parches de Crewdeck. El paquete propio firmado (12.2 a 12.6) sigue existiendo como origen alternativo (ver «Cuándo usar cada uno»). En Linux no cambia nada: la release oficial no trae binarios Linux y `github:tw93/Mole` allí es `core_package_not_found` («en Linux usa el paquete propio»).

**Origen.** Orden de siempre (`--from` > `core_source` de `config.toml` > por defecto); el valor por defecto en macOS es `github:tw93/Mole` (en los demás sistemas, el compilado con `CREWDECK_DEFAULT_SOURCE`). `github:tw93/Mole` (sin importar mayúsculas) es el único origen que activa este camino. `<api>` = `https://api.github.com` o `CREWDECK_GITHUB_API` (pruebas).

**Qué baja** (solo macOS, `arch` = `arm64` o `amd64` según `aarch64`/`x86_64`):

| Pieza | Cómo | Verificación |
|---|---|---|
| Lista de releases | `GET <api>/repos/tw93/Mole/releases?per_page=30`; elige la más nueva estable (no borrador ni prerelease) con tag exacto `V<x>.<y>.<z>` (se ignoran `-linux`, `-windows`); con `--version V1.75.0` (o `1.75.0`) elige ese tag | Una sola petición también en `core status` y `core update --check` |
| `SHA256SUMS` | asset de la release | Fuente de los hashes de los binarios (no está firmado: TLS) |
| `binaries-darwin-<arch>.tar.gz` | asset; contiene solo `analyze-darwin-<arch>` y `status-darwin-<arch>` | SHA256 contra `SHA256SUMS`; cualquier otra entrada, enlace o ruta con `..` → `core_integrity_failed` |
| zip del código | `GET <api>/repos/tw93/Mole/zipball/<tag>` (redirige a codeload) | El zip no figura en `SHA256SUMS`: se ancla al **commit** (comentario del zip, 40 hex) que `series.json` registra en `tested` para ese tag (si no coincide: tag movido, aborta); se comprueba que `VERSION=` del script `mole` es la del tag; su SHA256 queda en el manifiesto |

Límites: zip 64 MB comprimido y 256 MB descomprimido, 20 000 entradas; tar de binarios 64 MB y 16 entradas. Del zip solo se extraen `mole`, `mo`, `LICENSE`, `bin/`, `lib/` y `tests/` (los parches tocan algún `tests/*.bats`); rutas con `enclosed_name` (sin absolutas ni `..`), nunca se crea un enlace (un enlace simbólico dentro de lo que se instala es `core_integrity_failed`; los de fuera, como `.agents/skills/`, se ignoran sin tocarlos).

**Parches.** La serie vive en el repo, en `patches/macos/` (`0001-no-self-update.patch`, `0002-json-events.patch` y `series.json`) y se embebe en el binario con `include_bytes!`, así que funciona sin el repo. `series.json`:

```json
{ "format": 1, "os": "macos", "level": 1, "min_crewdeck": "0.1.0", "max_fuzz": 1,
  "tested": [ { "tag": "V1.75.0", "commit": "9c8d45cf…" } ],
  "patches": [ { "name": "0001-no-self-update.patch", "covers": "P-18 …", "contract": "…" } ] }
```

`level` es el `N` de `cd<N>`; sube cuando cambia algún parche sin cambiar Mole. `tested` son las versiones contra las que se probó y su commit. Orden y metadatos (qué cubre cada parche y qué contrato v1 sostiene) están ahí. Los parches de `patches/macos/` son **idénticos** a `vendor/patches/macos/` (los que `build-mole.sh` aplica al paquete propio); un test lo comprueba. Solo hay serie para macOS: los parches de Linux tocan Go y shell y se siguen aplicando al compilar el paquete propio.

Se aplican en este orden con `patch -p1 -N -f --no-backup-if-mismatch -F<max_fuzz>` sobre una copia en `.staging/`. Se admite desplazamiento de líneas (lo normal entre versiones) y fuzz solo hasta `max_fuzz` (1; el valor por defecto de `patch` es 2, que acepta contextos que ya no significan lo mismo). Si un parche no aplica → `core_incompatible` con el nombre del parche, la versión de Mole y el rechazo de `patch`; nada se instala, `current` y `previous` quedan como estaban y el CLI y la app siguen con la versión parcheada anterior. **Nunca se ejecuta ni se instala un Mole sin parchear.** El comando del mantenedor es `scripts/update-mole.sh patches [<tag>]` (reproduce el conflicto en `target/update-mole/patches-<tag>/` y explica cómo regenerar el parche).

**Árbol instalado.** Igual que el paquete propio de macOS: `mole`, `mo`, `bin/` (los `*.sh` del zip y los dos binarios oficiales renombrados `bin/analyze-go` y `bin/status-go`, sin tocar), `lib/`, `LICENSE`, `CREWDECK-NOTICE.md` y `.crewdeck-manifest.json`; modos 644 o 755. (Con V1.75.0, `mole`, `mo`, `lib/`, `bin/*.sh` y `LICENSE` salen **idénticos byte a byte** a los del paquete propio `1.75.0-cd1`; solo cambian los binarios Go, que aquí son los oficiales.)

**Versión.** `<versión de Mole>-cd<N>` en el nombre del árbol y en `version` (`1.75.0-cd1`; el `+` no vale en nombres de directorio); en pantalla (`core status`, `core update`, mensajes) se muestra `1.75.0+cd1`. El orden es el de siempre (12.4) con `N` = `build_rev`; `update` sin `--version` no baja a una versión más antigua que la instalada, y con la misma versión y nivel dice `already_current` (con `--reinstall` se vuelve a construir desde la release oficial, p. ej. para pasar de un paquete propio `1.75.0-cd1` al construido en esa máquina; el árbol de igual nombre se sustituye solo tras pasar la prueba de humo).

**Manifiesto.** Es un `manifest.json` normal (12.3) construido en la máquina: `mole` (versión, `ref` = tag, `commit` del zip), `build_rev` = nivel, `patches` con el SHA256 de cada parche aplicado, `archive` = el zip (nombre `Mole-<tag>-source.zip`, SHA256, tamaño), `files` de todo el árbol, `built_at` = hora de instalación y, además, `upstream`: `{ "source": "github:tw93/Mole", "tag", "patch_level", "patched_by" (versión de crewdeck), "assets": [ { "name", "sha256", "size", "listed" } ] }` (`listed` = figura en `SHA256SUMS`). Campo opcional: los paquetes propios no lo llevan.

**Prueba de humo.** La de 12.8 (`version`, `status_json`, `analyze_json`, `sudo_blocked`, `update_guard`) más `clean_json`: `mo clean --dry-run --json` con `HOME` de scratch sale con el emisor v1 (`emitter_version`, `command: clean`, `mode: preview`) y cumple el mapeo `ActionReport`. En macOS Mole sondea `sudo -n …` al preparar `clean`: esos sondeos (`-n`, no preguntan ni escalan, el falso sale con 1) se admiten; cualquier otra llamada a `sudo` falla la prueba. Si falla, aborta sin tocar lo instalado. `core rollback` usa la prueba de 12.8 sin `clean_json`.

**Contrato.** `Installed.origin` (`"github:tw93/Mole"`; ausente en paquetes propios), `Smoke.clean_json` (`true` en este origen; ausente si no se probó). `signature` = `unsigned` (la release oficial no tiene firma minisign; `doctor core_signature` lo da por bueno con detalle de tag, SHA256 y nivel de parches, sin `warn`). `core update --check` (solo lectura, una petición) devuelve el `core_status` con `available` rellenado.

**Cuándo usar cada origen.**

| Origen | Cuándo | Qué hace |
|---|---|---|
| `github:tw93/Mole` (por defecto en macOS) | Uso normal con red | Última release oficial + parches en el cliente, SHA256 de los binarios, prueba de humo, sin firma minisign |
| Paquete propio (`--from <carpeta\|URL>`, `core_source`, `github:<dueño>/crewdeck`; `install.sh --from`) | Sin red o red restringida, máquina sin `patch`, mini PC Linux, versión probada y firmada por el mantenedor, o cuando un parche aún no aplica a la última release | Mole parcheado ya compilado, firma minisign si hay clave, instalación idéntica entre máquinas |

**Errores.** Sin red o API caída → `core_source_unavailable`; límite de 60 peticiones/hora sin token → `core_source_unavailable` con la hora de reinicio (token: 12.5; este camino hace 1 petición en `status`/`--check` y unas 4 en `update`); release o binarios de esta arquitectura ausentes, o Linux → `core_package_not_found`; hash, tag movido, archivo inseguro, tar o zip raros → `core_integrity_failed`; parche que no aplica o `patch` ausente → `core_incompatible`; prueba de humo → `core_smoke_failed`. En todos, sin cambios en `<datos>` (el `.staging/` se borra).

**Primera instalación.** Pasa por el mismo camino y las mismas comprobaciones: tras instalar `crewdeck`, `crewdeck core update` (macOS, sin `--from`) instala el Mole oficial **ya parcheado**; `install.sh --official-mole` hace exactamente eso (por defecto `install.sh --from <dist>` sigue instalando el paquete propio). La app, al detectar que no hay Mole, debe lanzar `crewdeck core update` sin `--from`.

### 12.12 Desinstalar desde Mayordomo (U5)

La app desinstala sin Terminal con `software leftovers` (hoja de confirmación: `exacta`/`probable` marcadas, `compartido` desmarcado
con aviso, frase `DESINSTALAR`) y `software uninstall --apply` (progreso, cancelación, resultado parcial, «Abrir Papelera» y «Deshacer»
con las rutas de la Papelera del core). Homebrew solo muestra `brew uninstall --cask`; apps protegidas sin botón; sin Acceso total al
disco la hoja lo explica y no intenta el apply. Detalle y límites en `docs/uninstall.md`.

### 12.13 Tamaño de ventana, Inicio y revisión de U1 a U5 (F2)

- **Tamaño de la ventana (decisión del controlador, no se rediseña el layout).** El tamaño por defecto es `mín(1200 × 1072, área
  visible)` por eje, sin bajar de 960 × 640 (`WindowSizing`): garantiza que la ventana cabe en la pantalla, **no** que no haya
  scroll. **Sin scroll solo si el área visible ≥ ~1065 pt** (Médico: 1013 pt de contenido + 52 pt de barra de título); si no,
  scroll. En un portátil de 1440 × 900 (≈ 875 pt visibles) Médico desplaza ~190 pt y se acepta. **Agentes y Diagnóstico
  desplazan por diseño** (páginas largas). Lo que el
  usuario fije a mano manda (`NSWindow Frame main`).
- **Inicio lleva el logo vectorial, no un monigote** (lo pidió el usuario en U6): `Route.home.spriteID == nil`. Los demás
  apartados de la barra lateral y las cabeceras de pantalla sí llevan monigote.
- **Capturas obsoletas.** `u3/escena/escena-home.png` y `escena-mayordomo.png` del paquete de validación (muestran «?» y el botón
  de Terminal) se renombraron `ANTIGUA-*` con un `LEEME-ANTIGUAS.md`; no valen como prueba.
- **Tag de Mole no probado** (U1): exige `--allow-untested-tag <tag>` y su smoke corre con `HOME` de scratch, `sudo` falso y sin
  red en macOS (`docs/update-mole.md`). **Restos de desinstalar** (U2/U5): frontera tras el bundle id, genéricos y prefijos de
  proveedor `compartido`, cancelación con informe parcial y comprobaciones antes de cada ítem (`docs/uninstall.md`).

## 13. Referencias

- Borrador: `~/notes/journal/Personal/Apps/Ayudantes (app Mac)/Ayudantes - Plan CLI macOS y Linux con app de escritorio macOS.md`.
- Plan v1 (histórico): `Planes/2026-11-30-ayudantes-plan-ejecutable.md`.
- Plan v2 (histórico): `Planes/2026-11-30-ayudantes-plan-ejecutable-v2.md`.
- Plan v3 (histórico): `Planes/2026-11-30-crewdeck-plan-ejecutable-v3.md`.
- Mole macOS: https://github.com/tw93/Mole, tag `V1.75.0` (`9c8d45cfa256`); además, para la v4: `lib/manage/update.sh` (`update_mole`, `resolve_mole_source_path`, `check_for_updates`), `mole`, `Makefile` (`release-arm64`), `install.sh`, `bin/analyze.sh`.
- Mole Linux: https://github.com/tw93/Mole/tree/linux, tag `V0.8.0-linux` (`ad94984393f3`); `README.md`, `SYNC.md`, `mole`, `lib/core/common.sh`, `bin/clean.sh`, `bin/uninstall.sh`, `bin/update.sh`, `lib/clean/{rules,whitelist}.sh`, `lib/optimize/tasks.sh`, `cmd/status/metrics.go`, `cmd/analyze/json.go`, `scripts/build-release.sh`, `install.sh`, `docs/ledger.md`, `go.mod`.
- Releases oficiales (assets y `sha256`): https://github.com/tw93/Mole/releases/tag/V0.8.0-linux y https://github.com/tw93/Mole/releases/tag/V1.75.0.
- Estado a 30-11 para R20 y R21: punta de `linux` `572704022a37eb99f3aea809400ec5cf566c6eec`; punta de `main` `c6f5d7eb4cff039044c2c30a5b2ff42f78dba13e` (sin cambios en la v4, H-42).
- Licencia y marca: `LICENSE` (GPL-3.0) y `TRADEMARK.md` de Mole (nombre propio, sin insinuar respaldo, crédito a Mole; 12.7).
- GitHub: descarga de assets por API (https://docs.github.com/en/rest/releases/assets), releases inmutables (https://github.blog/changelog/2025-10-28-immutable-releases-are-now-generally-available/), `gh release verify` (https://cli.github.com/manual/gh_release_verify).
- Firma: minisign (paquete Debian `minisign` 0.11 en bookworm), crates `minisign-verify` 0.3.0 y `minisign` 0.10.0.
