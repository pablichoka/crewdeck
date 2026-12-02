# Licencias de las fuentes de datos del clasificador (R15, paso 0.5)

Qué se mira: de dónde salen las extensiones y categorías de `core/data/filetypes.toml`, si se pueden
redistribuir dentro de Crewdeck y con qué condiciones. Crewdeck será GPL-3.0 por Mole; **la licencia del
repo aún no está decidida y este documento no la fija**. No es asesoría legal: es la lectura de los
ficheros de licencia de cada fuente, con enlace.

## Resumen

| Fuente | Qué se usa | Licencia | Veredicto | ¿Se embebe? |
|---|---|---|---|---|
| GitHub Linguist v9.8.0 | `lib/linguist/languages.yml`: extensiones y nombres de fichero por lenguaje, con su `type` | MIT | **Redistribuible** conservando el aviso de copyright y el permiso | Sí, derivado (`filetypes.toml`) |
| shared-mime-info 2.4 | `data/freedesktop.org.xml.in`: globs `*.ext` por tipo MIME y jerarquía `sub-class-of` | GPL-2.0-or-later | **Redistribuible con Crewdeck bajo GPL-3.0** («or later»); no con una licencia permisiva | Sí, derivado (`filetypes.toml`) |
| UTI de macOS (`UTType`) | Conformidad de cada extensión con tipos del sistema | Licencia de software de macOS (Apple) | **No redistribuible**: sin concesión de licencia sobre sus datos | **No.** Ni se descarga ni se embebe |
| Tabla manual (`SEED_*` en `gen.py`) | Categorías y ambigüedades fijadas por el plan | Propia (la del repo, aún sin decidir) | Libre | Sí |

## GitHub Linguist (MIT)

- Licencia: MIT, «Copyright (c) 2017 GitHub, Inc.».
  Enlace: <https://github.com/github-linguist/linguist/blob/v9.8.0/LICENSE>
  (SHA-256 del fichero en esa etiqueta: `7717070c5a8c85440ff2312930bb30dd19002ab5bc235c9800042767f6f5242f`).
- Fichero usado: <https://github.com/github-linguist/linguist/blob/v9.8.0/lib/linguist/languages.yml>
  (SHA-256 `bd94f41e98cbba24ccd0aa4349fa785a908e0a00dafdca878b14ba3d14f2b0ef`, fijado en
  `tools/gen_filetypes/sources.lock.json`). Solo se leen `type`, `extensions` y `filenames`. No se usan
  las gramáticas ni las muestras del repo de Linguist, que llevan licencias propias.
- Condición: conservar el aviso de copyright y el texto del permiso «en todas las copias o partes
  sustanciales». Se cumple de dos maneras: la cabecera de `core/data/filetypes.toml` nombra la fuente, la
  versión y el copyright, y el texto completo del permiso está al final de este documento.
- **Acción pendiente de quien tenga permiso sobre `NOTICE`** (esta tarjeta no puede tocarlo): añadir una
  línea «Datos de extensiones derivados de GitHub Linguist (MIT, © 2017 GitHub, Inc.) y de shared-mime-info
  (GPL-2.0-or-later)».
- Compatibilidad con GPL-3.0: la MIT es compatible; el derivado sale bajo los términos de Crewdeck y
  conserva el aviso MIT.

## shared-mime-info (GPL-2.0-or-later)

- La propia base de datos lo dice en su cabecera: «You may redistribute copies of freedesktop.org.xml under
  the terms of the GNU General Public License version 2 or later».
  Fichero: <https://gitlab.freedesktop.org/xdg/shared-mime-info/-/blob/2.4/data/freedesktop.org.xml.in>
  (SHA-256 `d8deef937f79334f99e3131740105fca4bb99db9ffbb43ab5068ff862f9e5431`).
  Texto de la licencia: <https://gitlab.freedesktop.org/xdg/shared-mime-info/-/blob/2.4/COPYING>
  (GPL-2.0).
- La cláusula «or later» permite elegir GPL-3.0, así que los datos derivados son compatibles con Crewdeck
  bajo GPL-3.0.
- **Si el repo acaba con una licencia no GPL** (MIT, Apache…), este derivado no podría ir dentro. En ese caso
  hay que quitar la fuente de `gen.py` y regenerar; no hay interruptor para ello hoy, y cambiarlo sería una
  tarjeta pequeña. Es lo que depende de la decisión de licencia del repo.
- Lo que sale al fichero de datos son cadenas de extensión y nuestra categoría; la categoría se asigna con
  tablas propias (`MIME_EXACT` y `MIME_PREFIX` en `gen.py`). Aun así se trata como obra derivada, por
  prudencia.

## UTI de Apple (`UTType`)

- Los tipos del sistema son parte de macOS. El contrato de licencia de macOS dice que el software, los datos
  y la documentación que lo acompañan se licencian («licensed, not sold») solo para uso en un equipo Apple,
  con «all rights not expressly granted» reservados (cláusula 1.A), y que no se puede «rent, lease, lend,
  sell, redistribute or sublicense» (cláusula 2.J).
  Contrato de macOS Tahoe 26: <https://www.apple.com/legal/sla/docs/macOSTahoe.pdf>
  (lista de contratos: <https://www.apple.com/legal/sla/>).
  Documentación de la API (sin licencia de datos): <https://developer.apple.com/documentation/uniformtypeidentifiers>
- No hay licencia que permita copiar la base de datos de tipos de Apple a un repo público, ni existe una
  copia descargable: solo existe en el Mac.
- **Veredicto: no se embebe ni se commitea ninguna salida de UTI**, y el generador no la lee. Por tanto
  `filetypes.toml` no depende de UTI y se reproduce byte a byte en Docker, sin Mac.
- Qué se conserva: `tools/gen_filetypes/uti_dump.swift`, que corre en el Mac (solo lectura, con el `swift`
  de Command Line Tools) y, dada una lista de extensiones sin clasificar, sugiere una categoría de Crewdeck.
  Es una ayuda para que R17 decida qué escribir a mano en `filetypes.overrides.toml`; lo que se escribe es la
  decisión de categoría (un hecho propio), no la salida de Apple.
- **Cambio frente al plan v1**: allí `gen.py` consumía la jerarquía UTI. Aquí no, por lo anterior (y porque
  dependía de la versión de macOS y rompería el requisito de generador determinista en Docker).

## Herramientas del generador (no se distribuyen)

- PyYAML 6.0.2, MIT, <https://github.com/yaml/pyyaml/blob/6.0.2/LICENSE>: se instala dentro del contenedor
  efímero `python:3-slim` y solo lee `languages.yml`. No forma parte de ningún artefacto de Crewdeck.
- Las descargas (Linguist, shared-mime-info, PyYAML) ocurren dentro del contenedor, con el SHA-256 de cada
  fuente comprobado contra `sources.lock.json`. Si alguien cambia el contenido de una etiqueta, el generador
  falla en lugar de escribir datos distintos.

## Texto del permiso de Linguist (MIT)

```
Copyright (c) 2017 GitHub, Inc.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation
files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.
```
