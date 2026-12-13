import Foundation

/// Quitar de un análisis lo que ya no está (movido a la Papelera o desaparecido), sin repetirlo entero.
extension Analyze {
    /// `path` es `removed` o está dentro de él.
    public static func isInside(_ path: String, _ removed: String) -> Bool {
        path == removed || path.hasPrefix(removed.hasSuffix("/") ? removed : removed + "/")
    }

    /// Sin las entradas y los ficheros grandes que sean `paths` o estén dentro de ellos. El total baja lo que
    /// pesaban las entradas quitadas (exacto: es lo que contaban). El número de ficheros solo baja si lo quitado
    /// son ficheros (el de una carpeta se sabe al reanalizar). Una entrada que CONTIENE algo quitado (sin serlo)
    /// baja lo que pesaba lo quitado: `sizes` lo da por ruta (solo hace falta para ancestros).
    public func removing(_ paths: Set<String>, sizes: [String: Int] = [:]) -> Analyze {
        guard !paths.isEmpty else { return self }
        func gone(_ path: String) -> Bool { paths.contains { Self.isInside(path, $0) } }
        var dropped = 0
        var droppedFiles = 0
        var kept: [Entry] = []
        for entry in entries {
            if gone(entry.path) {
                dropped += entry.sizeBytes
                if !entry.isDir { droppedFiles += 1 }
                continue
            }
            let inside = paths.filter { Self.isInside($0, entry.path) && $0 != entry.path }
            let delta = inside.reduce(0) { $0 + (sizes[$1] ?? 0) }
            if delta > 0 {
                dropped += delta
                kept.append(
                    Entry(
                        name: entry.name, path: entry.path, sizeBytes: max(0, entry.sizeBytes - delta), isDir: entry.isDir,
                        scanStatus: entry.scanStatus, kind: entry.kind, insight: entry.insight, cleanable: entry.cleanable,
                        mounted: entry.mounted, lastAccess: entry.lastAccess))
            } else {
                kept.append(entry)
            }
        }
        let large = largeFiles.map { $0.filter { !gone($0.path) } }
        guard kept.count != entries.count || dropped > 0 || large?.count != largeFiles?.count else { return self }
        return Analyze(
            path: path, overview: overview, scanStatus: scanStatus, totalBytes: max(0, totalBytes - dropped),
            totalFiles: totalFiles.map { max(0, $0 - droppedFiles) }, entries: kept.sorted { $0.sizeBytes > $1.sizeBytes },
            largeFiles: large, unread: unread)
    }

    /// Sin lo que ya no existe en disco según `exists` (defensa contra una caché de Mole rancia).
    public func removingMissing(_ exists: (String) -> Bool) -> Analyze {
        let missing = Set(entries.map(\.path).filter { !exists($0) } + (largeFiles ?? []).map(\.path).filter { !exists($0) })
        return removing(missing)
    }
}
