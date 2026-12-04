# Desinstalar desde Mayordomo (U5)

Mayordomo desinstala apps de macOS dentro de la app, sin Terminal. Usa el núcleo de U2
(`crewdeck software leftovers` y `crewdeck software uninstall`, `contracts/v1.md` §5.5 y §5.6).

## Flujo

1. **«Desinstalar…»** en cada fila y en el panel de la fila seleccionada. Lanza `software leftovers <ruta del .app>` (solo lectura).
2. **Hoja de confirmación** (misma mecánica que Barrendero): nombre, versión, ruta, tamaño del `.app`, restos agrupados por
   confianza (`exacta`, `probable`, `compartido`) con tamaño por ítem y total, casillas, «Mostrar en Finder» por ítem.
   - Marcados por defecto: `.app`, `exacta` y `probable`. `compartido` sale desmarcado y con aviso.
   - Hay que escribir `DESINSTALAR` (la frase del core) para activar el botón.
   - Si la app está abierta, el botón queda deshabilitado hasta pulsar «Comprobar de nuevo». Crewdeck no cierra apps.
   - Con 300+ restos la lista tiene altura acotada con scroll y un resumen («340 restos · 302 marcados»).
3. **Ejecución:** `software uninstall <app> --items … --apply --confirm DESINSTALAR`, con barra de progreso y «Cancelar»
   (SIGTERM: el core para entre ítems). Un candado global impide dos operaciones destructivas a la vez.
4. **Resultado:** movidos a la Papelera y espacio liberado (de verdad al vaciarla), fallidos con su motivo exacto,
   «Abrir Papelera» y «Deshacer». Después se refresca la lista y la caché de Mayordomo.

## Casos

| Caso | Comportamiento |
|---|---|
| Homebrew | Se muestra `brew uninstall --cask <cask>` con «Copiar»; Crewdeck no ejecuta Homebrew |
| App protegida o de sistema | Sin botón; la fila dice «Protegida» y el panel da el motivo |
| Fila sin `.app` en /Applications ni ~/Applications | Sin botón («Sin .app») |
| Sin Acceso total al disco | La hoja explica el permiso y abre Ajustes; no intenta el `apply` |
| `needs_privileges` aun con permiso | Se enseña el motivo exacto por ítem (no se presenta como «necesita sudo»); a mano: arrastrar a la Papelera desde Finder |
| Sin restos | Solo el `.app` |

## Deshacer

Usa las rutas de la Papelera que devuelve el core (`trash_path`) y las mueve de vuelta a su sitio original
(si el sitio original ya existe, no lo pisa y lo informa). Finder no guarda «Volver a poner» porque el core no
escribe esos metadatos: la restauración manual desde la Papelera también vale.

## Límites

- No cubre `/Library`, LaunchDaemons ni `~/.config` (límite del core U2).
- Reintentar solo los restos fallidos con el `.app` ya movido no es posible con el core actual.
- Pruebas: `FixtureRunner` y Papelera falsa; nunca el binario ni la Papelera reales.
