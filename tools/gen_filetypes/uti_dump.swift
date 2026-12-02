// Solo lectura: pregunta a macOS (UTType) de qué categoría de Crewdeck es cada extensión.
//
// Uso (en el Mac, con el `swift` de Command Line Tools):
//   crewdeck filetypes coverage ~ | awk -F'\t' 'NF==2 {print $2}' | swift tools/gen_filetypes/uti_dump.swift
// Lee una extensión por línea (stdin) y escribe «extensión<TAB>categoría» solo de las que
// reconoce. Es una ayuda para escribir filetypes.overrides.toml (R17): su salida NO se
// commitea ni entra en filetypes.toml (los datos de UTI son de Apple; ver docs/recon/licencias.md).
import Foundation
import UniformTypeIdentifiers

// De más específico a más general: la primera que cumple gana.
let checks: [(String, UTType)] = [
    ("disk_image", .diskImage), ("archive", .archive), ("font", .font),
    ("executable", .executable), ("database", .database),
    ("image", .image), ("video", .movie), ("audio", .audio),
    ("book", .epub), ("design", .threeDContent),
    ("code", .sourceCode), ("data", .json), ("data", .xml), ("data", .yaml), ("data", .commaSeparatedText),
    ("config", .propertyList), ("document", .pdf), ("document", .spreadsheet),
    ("document", .presentation), ("document", .text),
]

while let line = readLine() {
    let ext = line.trimmingCharacters(in: .whitespaces).lowercased()
    if ext.isEmpty || ext.hasPrefix("(") { continue }
    guard let t = UTType(filenameExtension: ext), !t.isDynamic else { continue }
    if let hit = checks.first(where: { t.conforms(to: $0.1) }) {
        print("\(ext)\t\(hit.0)")
    }
}
