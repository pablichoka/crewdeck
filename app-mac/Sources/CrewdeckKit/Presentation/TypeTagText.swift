import Foundation

/// Textos de la etiqueta de tipo (3.8) y de su burbuja.
public enum TypeTagText {
    /// Texto de la etiqueta: `kind.label` tal cual; `nil` → sin etiqueta.
    public static func label(_ kind: Kind) -> String? { kind.label }

    /// Burbuja de un fichero: `.heic · 4,2 MB`; sin extensión, solo el tamaño; sin etiqueta, `nil`.
    public static func hover(_ kind: Kind, sizeBytes: Int) -> String? {
        guard kind.label != nil else { return nil }
        let size = Bytes.format(sizeBytes)
        guard let ext = kind.extension, !ext.isEmpty else { return size }
        return ".\(ext) · \(size)"
    }

    /// Etiqueta del Mayordomo (I-09): `source` en mayúsculas (`APP`, `HOMEBREW`).
    public static func label(source: String) -> String? {
        source.isEmpty ? nil : source.uppercased()
    }

    /// Burbuja del Mayordomo: `<source> · <tamaño>`; sin tamaño, solo el origen.
    public static func hover(source: String, sizeBytes: Int?) -> String? {
        guard !source.isEmpty else { return nil }
        guard let sizeBytes else { return source }
        return "\(source) · \(Bytes.format(sizeBytes))"
    }
}
