# R12: cableado fuera de la lista de rutas (D5, aceptado)

La revisión C6 (D5) señaló que el commit de R12 (`369ceec`) tocó, además de los `*Actions*.swift` de la ficha,
estos ficheros de `app-mac/`:

- `Sources/CrewdeckUI/Screens/Cartografo/CartografoModel.swift` y `CartografoScreen.swift`
- `Sources/CrewdeckUI/Screens/Mayordomo/MayordomoModel.swift` y `MayordomoScreen.swift`
- `Sources/CrewdeckUI/Shell/AppShell.swift`
- `Sources/CrewdeckSnapshots/main.swift`

**Decisión (controlador, por delegación del usuario): se acepta.** Es cableado imprescindible: la Papelera, el botón
de Terminal, la hoja de confirmación y el candado de cierre tienen que colgar de las pantallas y del armazón, y las
capturas deben mostrar los estados nuevos. No hay lógica de negocio en esos cambios (vive en
`CrewdeckKit/Actions/` y en los `*Actions*.swift`). Las fichas futuras que añadan acciones a una pantalla deben
listar su modelo, su pantalla y `AppShell.swift` como rutas permitidas.
