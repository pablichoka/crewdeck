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
   (SIGTERM: el core para entre ítems y devuelve el informe parcial). Un candado global impide dos operaciones
   destructivas a la vez. Justo antes de mover cada ítem el core repite «¿está la app abierta?» y, para los
   `LaunchAgents`, «¿lo tiene cargado launchd?» (`launchctl print gui/<uid>/<etiqueta>`, sin sudo): un agente cargado
   se deja donde está con su motivo.
4. **Resultado:** movidos a la Papelera y espacio liberado (de verdad al vaciarla), fallidos con su motivo exacto,
   «Abrir Papelera» y «Deshacer». Después se refresca la lista y la caché de Mayordomo.
   - **Cancelado a mitad:** la hoja enseña igualmente lo ya movido (con «Deshacer» y «Abrir Papelera») y cuántos
     quedaron sin tocar. Solo si el core muere sin escribir el informe (SIGKILL) no hay lista y la hoja remite a la Papelera.

## Casos

| Caso | Comportamiento |
|---|---|
| Homebrew | Se muestra `brew uninstall --cask <cask>` con «Copiar»; Crewdeck no ejecuta Homebrew |
| App protegida o de sistema | Sin botón; la fila dice «Protegida» y el panel da el motivo |
| Fila sin `.app` en /Applications ni ~/Applications | Sin botón («Sin .app») |
| Sin Acceso total al disco | La hoja explica el permiso y abre Ajustes; no intenta el `apply` |
| El `.app` pide administrador (es de otro usuario o de root) | La app pasa `--finder-auth`: lo mueve Finder y macOS pide la contraseña (Crewdeck no la ve). La primera vez pide también permiso de Automatización. «Deshacer» puede no poder devolverlo: «Volver a poner» en Finder |
| Sin restos | Solo el `.app` |
| Resto de otra app con un id parecido (`com.acme.foo2` al quitar `com.acme.foo`) | No se ofrece: tras el id solo vale el fin o `.componente` (`contracts/v1.md` §5.5, «Frontera del bundle id») |
| Carpeta con nombre genérico (`Helper`, `Music`, `Mail`…) o prefijo en carpeta de proveedor | `compartido`, siempre desmarcado. La lista de nombres genéricos está en `core/data/leftovers.toml` |
| LaunchAgent cargado en launchd | Se deja donde está («descárgalo y repite»); el resto se mueve |

## Deshacer

Usa las rutas de la Papelera que devuelve el core (`trash_path`) y las mueve de vuelta a su sitio original
(si el sitio original ya existe, no lo pisa y lo informa). Finder no guarda «Volver a poner» porque el core no
escribe esos metadatos: la restauración manual desde la Papelera también vale.

## Límites

- No cubre `/Library`, LaunchDaemons ni `~/.config` (límite del core U2).
- Reintentar solo los restos fallidos con el `.app` ya movido no es posible con el core actual.
- Pruebas: `FixtureRunner` y Papelera falsa; nunca el binario ni la Papelera reales.
