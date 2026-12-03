import CrewdeckKit
import SwiftUI

/// Etiqueta de tipo de fichero (3.8): texto en mayúsculas con el acento de la sección y, al pasar el
/// ratón o con el foco de teclado, una burbuja inmediata (no `.help`, que tarda un segundo).
public struct TypeTag: View {
    public let text: String
    /// Contenido de la burbuja: `.heic · 4,2 MB`, o `APP · 1,2 GB` en el Mayordomo.
    public let hover: String
    public let spoken: String
    let accent: Color
    let forceHover: Bool

    /// Burbuja del tag por debajo: la primera fila no tiene sitio encima (la lista recorta lo que sobresale).
    let bubbleBelow: Bool

    @State private var hovering = false
    @FocusState private var focused: Bool

    public init(text: String, hover: String, spoken: String? = nil, accent: Color, forceHover: Bool = false, bubbleBelow: Bool = false) {
        self.text = text
        self.hover = hover
        self.spoken = spoken ?? "\(text), \(hover)"
        self.accent = accent
        self.forceHover = forceHover
        self.bubbleBelow = bubbleBelow
    }

    /// Etiqueta de un fichero del Cartógrafo; `nil` si `kind.label` es nulo (no hay etiqueta).
    public static func file(_ kind: Kind, sizeBytes: Int, accent: Color = Theme.cyan, forceHover: Bool = false) -> TypeTag? {
        guard let text = TypeTagText.label(kind), let hover = TypeTagText.hover(kind, sizeBytes: sizeBytes) else { return nil }
        let size = Bytes.format(sizeBytes)
        let ext = kind.extension.flatMap { $0.isEmpty ? nil : $0 }
        let spoken = [text.capitalized, ext.map { "punto \($0)" }, size].compactMap { $0 }.joined(separator: ", ")
        return TypeTag(text: text, hover: hover, spoken: spoken, accent: accent, forceHover: forceHover)
    }

    /// Etiqueta del Mayordomo (I-09): `source` en mayúsculas.
    public static func source(_ source: String, sizeBytes: Int?, accent: Color = Theme.amber, forceHover: Bool = false, bubbleBelow: Bool = false) -> TypeTag? {
        guard let text = TypeTagText.label(source: source), let hover = TypeTagText.hover(source: source, sizeBytes: sizeBytes)
        else { return nil }
        return TypeTag(text: text, hover: hover, accent: accent, forceHover: forceHover, bubbleBelow: bubbleBelow)
    }

    public var body: some View {
        Text(text)
            .font(Typography.label)
            .tracking(11 * 0.06)
            .foregroundStyle(accent)
            .padding(.vertical, 2)
            .padding(.horizontal, 6)
            .background(accent.opacity(0.1))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(accent.opacity(0.6), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .fixedSize()
            .overlay(alignment: .topLeading) {
                if hovering || focused || forceHover {
                    Text(hover)
                        .font(Typography.mono(11))
                        .foregroundStyle(Theme.text)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .background(Theme.surface2)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(accent.opacity(0.6), lineWidth: 1))
                        .fixedSize()
                        .offset(y: bubbleBelow ? 24 : -28)
                        .allowsHitTesting(false)
                }
            }
            .onHover { hovering = $0 }
            .focusable()
            .focused($focused)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
    }
}
