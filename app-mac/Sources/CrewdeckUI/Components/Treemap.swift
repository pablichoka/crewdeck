import CoreGraphics
import CrewdeckKit
import SwiftUI

/// Rectángulo de un elemento: `index` es su posición en la lista de entrada.
public struct TreemapCell: Equatable, Sendable {
    public let index: Int
    public let rect: CGRect
}

/// Reparto *squarified* de un nivel (Bruls et al.). Es el mismo algoritmo que la maqueta
/// `cartografo-lista-tipos.html`. Función pura: tamaños dentro, rectángulos fuera.
public enum TreemapLayout {
    /// Los tamaños ≤ 0 no tienen celda. El orden es de mayor a menor tamaño y, a igualdad, el de entrada,
    /// así que el mismo análisis da siempre el mismo dibujo.
    public static func squarify(sizes: [Int], in bounds: CGRect) -> [TreemapCell] {
        let ordered = sizes.enumerated().filter { $0.element > 0 }.sorted {
            $0.element != $1.element ? $0.element > $1.element : $0.offset < $1.offset
        }
        let total = ordered.reduce(0.0) { $0 + Double($1.element) }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return [] }

        let scale = Double(bounds.width * bounds.height) / total
        var rest = ordered.map { (index: $0.offset, area: Double($0.element) * scale) }[...]
        var (x, y, w, h) = (Double(bounds.minX), Double(bounds.minY), Double(bounds.width), Double(bounds.height))
        var cells: [TreemapCell] = []

        while !rest.isEmpty {
            let side = min(w, h)
            var count = 0
            var sum = 0.0
            var worst = Double.infinity
            for item in rest {
                let trySum = sum + item.area
                var rowMax = 0.0
                var rowMin = Double.infinity
                for other in rest.prefix(count) + [item] {
                    rowMax = max(rowMax, other.area)
                    rowMin = min(rowMin, other.area)
                }
                let ratio = max(side * side * rowMax / (trySum * trySum), trySum * trySum / (side * side * rowMin))
                if ratio > worst { break }
                worst = ratio
                sum = trySum
                count += 1
            }
            let thickness = sum / side
            var offset = 0.0
            for item in rest.prefix(count) {
                let length = item.area / thickness
                let rect = w >= h
                    ? CGRect(x: x, y: y + offset, width: thickness, height: length)
                    : CGRect(x: x + offset, y: y, width: length, height: thickness)
                cells.append(TreemapCell(index: item.index, rect: rect.intersection(bounds)))
                offset += length
            }
            if w >= h {
                x += thickness
                w -= thickness
            } else {
                y += thickness
                h -= thickness
            }
            rest = rest.dropFirst(count)
        }
        return cells
    }
}

/// Familia de color del gráfico (3.1); `kind.category` → familia, solo presentación.
public enum TreemapFamily: CaseIterable, Sendable {
    case folder, media, documents, code, archives, apps, design, system, other

    public init(category: String, isDir: Bool) {
        if isDir {
            self = .folder
            return
        }
        switch category {
        case "image", "video", "audio": self = .media
        case "document", "book", "mail": self = .documents
        case "code", "data", "config", "database": self = .code
        case "archive", "disk_image", "installer", "vm", "backup": self = .archives
        case "app", "executable": self = .apps
        case "design", "font": self = .design
        case "system", "temp", "log", "key": self = .system
        default: self = .other
        }
    }

    public var color: Color {
        switch self {
        case .folder: return Theme.cyan
        case .media: return Theme.chartMedia
        case .documents: return Theme.chartDocuments
        case .code: return Theme.chartCode
        case .archives: return Theme.chartArchives
        case .apps: return Theme.chartApps
        case .design: return Theme.chartDesign
        case .system: return Theme.chartSystem
        case .other: return Theme.chartUnclassified
        }
    }

    public var title: String {
        switch self {
        case .folder: return "Carpetas"
        case .media: return "Imagen, vídeo, audio"
        case .documents: return "Documentos"
        case .code: return "Código y datos"
        case .archives: return "Comprimidos e instaladores"
        case .apps: return "Apps"
        case .design: return "Diseño y fuentes"
        case .system: return "Sistema y temporales"
        case .other: return "Sin clasificar"
        }
    }
}

public struct TreemapItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let sizeBytes: Int
    public let isDir: Bool
    public let family: TreemapFamily

    public init(id: String, name: String, sizeBytes: Int, isDir: Bool, category: String) {
        self.id = id
        self.name = name
        self.sizeBytes = sizeBytes
        self.isDir = isDir
        self.family = TreemapFamily(category: category, isDir: isDir)
    }
}

/// Treemap de un nivel dibujado con `Canvas`, con leyenda. Clic selecciona; doble clic abre carpetas.
public struct TreemapView: View {
    let items: [TreemapItem]
    let selected: Set<String>
    let onSelect: (TreemapItem) -> Void
    let onOpen: (TreemapItem) -> Void

    public init(
        items: [TreemapItem], selected: Set<String>, onSelect: @escaping (TreemapItem) -> Void,
        onOpen: @escaping (TreemapItem) -> Void
    ) {
        self.items = items
        self.selected = selected
        self.onSelect = onSelect
        self.onOpen = onOpen
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                let cells = TreemapLayout.squarify(sizes: items.map(\.sizeBytes), in: CGRect(origin: .zero, size: proxy.size))
                Canvas { context, _ in
                    for cell in cells { draw(cell, in: context) }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { hit($0.location, cells, onOpen) })
                .simultaneousGesture(SpatialTapGesture().onEnded { hit($0.location, cells, onSelect) })
            }
            .frame(height: 220)
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
            .accessibilityLabel("Mapa de tamaños de \(items.count) elementos")
            legend
        }
    }

    private func hit(_ point: CGPoint, _ cells: [TreemapCell], _ action: (TreemapItem) -> Void) {
        guard let cell = cells.first(where: { $0.rect.contains(point) }) else { return }
        action(items[cell.index])
    }

    private func draw(_ cell: TreemapCell, in context: GraphicsContext) {
        let item = items[cell.index]
        let color = item.family.color
        let rect = cell.rect.insetBy(dx: 1, dy: 1)
        guard rect.width > 0, rect.height > 0 else { return }
        let isSelected = selected.contains(item.id)
        let path = Path(roundedRect: rect, cornerRadius: 3)
        context.fill(path, with: .color(color.opacity(isSelected ? 0.4 : 0.18)))
        context.stroke(path, with: .color(color.opacity(isSelected ? 1 : 0.7)), lineWidth: isSelected ? 2 : 1)
        guard rect.width >= 70, rect.height >= 34 else { return }
        var clipped = context
        clipped.clip(to: Path(rect))
        let name = Text((item.isDir ? "▸ " : "") + item.name).font(Typography.ui(12, semibold: true)).foregroundColor(Theme.text)
        let size = Text(Bytes.format(item.sizeBytes)).font(Typography.mono(11)).foregroundColor(Theme.muted)
        clipped.draw(name, at: CGPoint(x: rect.minX + 8, y: rect.minY + 6), anchor: .topLeading)
        clipped.draw(size, at: CGPoint(x: rect.minX + 8, y: rect.minY + 24), anchor: .topLeading)
    }

    private var legend: some View {
        let used = TreemapFamily.allCases.filter { family in items.contains { $0.sizeBytes > 0 && $0.family == family } }
        return HStack(spacing: 14) {
            ForEach(used, id: \.self) { family in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(family.color).frame(width: 10, height: 10)
                    Text(family.title).font(Typography.ui(12)).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}
