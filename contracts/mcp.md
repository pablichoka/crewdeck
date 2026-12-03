# Crewdeck: contrato MCP v1

`mcp_schema_version = 1` (constante `MCP_SCHEMA_VERSION` en `core/src/mcp/tools.rs`; el servidor la da en
`initialize.result._meta.crewdeck.mcp_schema_version`, junto a `contract_schema_version`, la del contrato JSON v1 de
`v1.md`). Es independiente de `schema_version` de `v1.md`: este número cambia cuando cambia el **catálogo de
herramientas** (nombres, argumentos, anotaciones), no los `data` de cada comando, que siguen a `v1.md`.

Cómo se conecta, el modelo de amenazas y la política de `allow_apply` están en `docs/mcp.md`.

## Transporte y protocolo

stdio, JSON-RPC 2.0, un mensaje por línea. Especificación MCP **2025-11-25**; también `2025-06-18`. No se anuncian
`2025-03-26` ni `2024-11-05` (admiten lotes JSON-RPC, que este servidor rechaza con `-32600`): quien las pida recibe
`2025-11-25`. Capacidades: solo `tools`. Mensajes: `initialize`, `notifications/initialized`, `ping`, `tools/list`,
`tools/call`, `notifications/cancelled`.

## Resultado de `tools/call`

```json
{ "content": [{"type": "text", "text": "…resumen breve…"}],
  "structuredContent": { "schema_version": 1, "kind": "…", "os": "…", "backend": "mole", "data": { } },
  "isError": false }
```

- `structuredContent` es el envoltorio de `v1.md` §1 (`os` y `backend` solo en `status`, `analyze`, `clean`, `optimize`,
  `software`). En fallo, `isError: true` y el envoltorio de error (`kind: "error"`, `error.kind` de `v1.md` §2).
  Las herramientas anuncian un `outputSchema` mínimo (`schema_version` y `kind`), que cumplen los dos casos y también el
  error interno por pánico de una herramienta (`error.kind: "internal"`).
- `structuredContent.mcp` (opcional, objeto): `truncated` = `[{path, total, shown}]` por cada lista recortada (`path`
  relativo al envoltorio, p. ej. `data.items`), y `preview` en las vistas previas cuando `allow_apply` está activo
  (`preview_id`, `expires_in_seconds`, `apply_tool`, `confirm`, `note`).
- Argumentos que no cumplen el `inputSchema`, rutas prohibidas y cualquier error del backend: `isError: true` con
  `error.kind` `usage` (entrada) o el que corresponda (`backend_unavailable`, `backend_failed`…). Solo una herramienta
  desconocida o `params` mal formados son error de protocolo (`-32602`).

## Catálogo

| Herramienta | Argumentos | `kind` de `data` | `readOnlyHint` | `destructiveHint` | Publicada |
|---|---|---|---|---|---|
| `crewdeck_status` | – | `status` | sí | no | siempre |
| `crewdeck_analyze` | `path` string 1..4096 (obligatorio); `depth` entero 1..3 | `analyze` | sí | no | siempre |
| `crewdeck_clean_preview` | – | `clean` (`mode: preview`) | sí | no | siempre |
| `crewdeck_optimize_preview` | – | `optimize` (`mode: preview`) | sí | no | siempre |
| `crewdeck_software_list` | – | `software` | sí | no | siempre |
| `crewdeck_core_status` | – | `core_status` (sin red) | sí | no | siempre |
| `crewdeck_doctor` | – | `doctor` (sin red) | sí | no | siempre |
| `crewdeck_filetype` | exactamente uno de `path` (1..4096) o `extension` (1..32) | `filetype` | sí | no | siempre |
| `crewdeck_clean_apply` | `preview_id` string 1..64, `confirm` string (obligatorios) | `clean` (`mode: applied`) | no | sí | `[mcp] allow_apply = true` |
| `crewdeck_optimize_apply` | ídem | `optimize` (`mode: applied`) | no | sí | `[mcp] allow_apply = true` |

Todos los `inputSchema` llevan `additionalProperties: false`. `idempotentHint` es `true` en lectura y `false` en
`*_apply`; `openWorldHint` es `false` en todos.

`data` de `filetype` (único `kind` que no está en `v1.md`):

```json
{ "input": {"path": "…"} | {"extension": "png"}, "name": "foto.png", "is_dir": false,
  "kind": {"category": "image", "label": "IMAGEN", "extension": "png"} }
```

`kind` es el de `v1.md` §5.2 (clasificador de tipos). `analyze` con `depth > 1` añade a cada entrada expandida un campo
`children` (lista de entradas como las de `entries`, con `children` a su vez si `depth` es 3); es un campo opcional, así
que no sube `mcp_schema_version`.

## Reglas de compatibilidad

Añadir una herramienta, un argumento opcional o un campo opcional en `mcp` o en `data` **no** sube `mcp_schema_version`.
Quitar o renombrar una herramienta o un argumento, volver obligatorio uno opcional, o cambiar una anotación sí. Quien lee
ignora los campos desconocidos.

## Reglas de seguridad que forman parte del contrato

- Las herramientas `*_apply` no figuran en `tools/list` ni se pueden llamar sin `allow_apply = true`.
- Un `apply` exige `confirm` == `APLICAR` y un `preview_id` de la vista previa del mismo comando de menos de 30 minutos,
  de un solo uso; un solo `apply` a la vez; cada intento se registra en `<datos>/mcp-audit.log`.
- Ninguna herramienta devuelve contenido de ficheros; `analyze` rechaza las rutas sensibles de `docs/mcp.md`.
