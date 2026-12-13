# Pruebas y herramientas: uso responsable de pantalla

Crewdeck se desarrolla en un Mac donde el usuario trabaja a la vez. Las pruebas y las herramientas de captura
no deben hacer aparecer ventanas en su pantalla, ni robar el foco, ni dejarlas «haciendo recorridos». No es una
prohibición de mirar la interfaz: es la regla de hacerlo con la mínima presencia.

## Regla

1. **Toda `NSWindow` de pruebas o herramientas nace de `QuietWindow`** (`app-mac/Sources/CrewdeckFixtures/QuietWindow.swift`):
   no puede ser key ni main, no activa la app, ignora el ratón, sin sombra, nivel bajo el escritorio,
   `collectionBehavior [.stationary, .ignoresCycle, .transient]`, política de activación `.prohibited` (ni Dock ni
   Mission Control) y marco **fuera del área visible de todas las pantallas** (a la derecha del máximo `NSScreen.frame`).
   Se ordena con `orderBack`, nunca con `orderFront*`, `makeKey*` ni `NSApp.activate`.
2. La ventana sigue pintándose (`alphaValue` 1, backing `.buffered`): `cacheDisplay` y
   `CGWindowListCreateImage(.optionIncludingWindow, id)` ven su contenido, incluido el material (cristal) de la barra
   lateral. Se captura **la ventana por su id**, nunca «lo que hay en pantalla bajo un rectángulo»
   (`.optionOnScreenOnly` + rectángulo): fuera de pantalla no hay nada que ver ahí. Las hojas son ventanas hijas:
   se capturan aparte y se componen (`SceneCapture.shot`).
3. La ventana de una escena `Window` de SwiftUI (`CrewdeckScene`) no se puede subclasificar: `QuietWindow.quieten(_:)`
   le aplica lo mismo y evita que AppKit la encaje en pantalla.
4. Las teclas se prueban sin foco real: se envía el evento a la ventana (`performKeyEquivalent`) con
   `keyForTests = true` (ver `ConfirmSheetKeysTests`).
5. Limitación declarada: con la ventana inactiva los semáforos salen grises en la captura compuesta, y no hay
   foco visible ni estados de «pulsado» por ratón real. Si una tarjeta necesita ver algo de eso, que lo diga y lo
   haga una sola vez, con una sola ventana y brevemente.
6. Las tarjetas no abren `Crewdeck.app` ni ninguna `.app` con `open` mientras el usuario trabaja. **`build-app.sh`
   solo compila, empaqueta y firma; no abre la app.** Probar la app real queda para el usuario.

## Medición

```
app-mac/scripts/check-quiet.sh [tests|snapshots|scene|all]
```

Ejecuta `swift test` (`scripts/swift-test.sh`), `CrewdeckSnapshots` (sin bandera, `--ventana-real`, `--mayordomo`,
`--agentes`) y `CrewdeckScene`. En paralelo, `scripts/window-watch.swift` consulta `CGWindowListCopyWindowInfo`
cada 100 ms y registra toda ventana del proceso o de sus hijos que esté `kCGWindowIsOnscreen` y corte el rectángulo
de alguna pantalla. Sale con error si hubo una. No pide permisos ni abre ventanas.

Antes (4-dic-2026, pantallas 3440×1440 + 1800×1169): `swift test` 14 ventanas visibles (de 1,8 a 5,3 s cada una),
`CrewdeckSnapshots` 20 (hasta 3 s), `CrewdeckScene` 3 (una durante 25 s). Después: 0 en todo.

Ejecútalo tras tocar cualquier código que cree ventanas.

## Maquetación en la ventana real (F3)

`app-mac/scripts/f3-scene.sh <carpeta>` ejecuta `CrewdeckScene` con `SCENE_F3=1` (la escena `Window` de verdad, fuera de
pantalla, sin activar): Cartógrafo con 0/1/2 banners, hoja abierta/cerrada y 1200×1072, 1200×800 y el mínimo
(960×692), y las 8 pantallas con su banner de error a alto bajo. Mide sobre la captura compuesta que la barra lateral
tiene sus filas, la cabecera su título y la barra de acciones («Mover a la Papelera…») queda dentro de la ventana
(≥ 12 pt sobre el borde). Antes de F3: 9 de 18 casos de Cartógrafo fallaban (barra lateral vacía con 1–2 banners a
cualquier alto). Después: 34 de 34. (Se usa la variable de entorno y no `--f3` porque AppKit/SwiftUI se tragan los
argumentos con guiones y la ventana no llegaba a crearse.)

Patrón: `ScreenFrame` (cabecera + avisos fijos, región central que se encoge y desplaza, barra de acciones fija) y
`RouteContent` (guarda de tamaño: la pantalla mide exactamente lo que deja la ventana y recorta lo que no cabe).
`ErrorBanner` es compacto (2 líneas de mensaje, 2 de detalle; el detalle entero va en «Copiar detalle») y admite «x».

La prueba con la Papelera REAL (`F3TrashFlowTests.fullFlowWithRealFileManagerTrasher`) deja ficheros en la Papelera del
usuario, así que solo corre con `CREWDECK_REAL_TRASH=1` (nombre `crewdeck-f3-probe-<uuid>`).
