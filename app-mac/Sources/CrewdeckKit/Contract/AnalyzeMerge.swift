import Foundation

/// «Reintentar solo lo que falló»: se reanalizan únicamente las carpetas no leídas y su resultado se suma al
/// análisis que ya había, sin repetirlo entero.
extension Analyze {
    /// Las que un reintento puede arreglar: permiso (si ya se concedió el acceso) o un error puntual. Una que
    /// no existe o es de otro usuario no se arregla reintentando.
    public var retryableUnread: [Unread] {
        unread.filter { $0.reason == .permission || $0.reason == .error }
    }

    /// Suma los análisis de `retried` (ruta de la carpeta no leída → su análisis) a este. Una carpeta cuyo
    /// reintento falló no está en `retried` y sigue en `unread`. Lo que Mole no pudo leer no contaba nada, así
    /// que el tamaño de la carpeta se añade entero al total y a la entrada que la contiene.
    public func merging(retried: [String: Analyze]) -> Analyze {
        guard !retried.isEmpty else { return self }
        var remaining = unread.filter { retried[$0.path] == nil }
        var extraBytes = 0
        var extraFiles = 0
        var extraLarge: [LargeFile] = []
        var perEntry: [String: Int] = [:]
        for (path, sub) in retried {
            remaining += sub.unread
            extraBytes += sub.totalBytes
            extraFiles += sub.totalFiles ?? 0
            extraLarge += sub.largeFiles ?? []
            if let owner = entries.first(where: { path == $0.path || path.hasPrefix($0.path + "/") }) {
                perEntry[owner.path, default: 0] += sub.totalBytes
            }
        }
        let merged = entries.map { entry -> Entry in
            let pending = remaining.contains { $0.path == entry.path || $0.path.hasPrefix(entry.path + "/") }
            let status: ScanStatus = (entry.scanStatus == .partial && !pending) ? .complete : entry.scanStatus
            return Entry(
                name: entry.name, path: entry.path, sizeBytes: entry.sizeBytes + perEntry[entry.path, default: 0],
                isDir: entry.isDir, scanStatus: status, kind: entry.kind, insight: entry.insight,
                cleanable: entry.cleanable, mounted: entry.mounted, lastAccess: entry.lastAccess)
        }.sorted { $0.sizeBytes > $1.sizeBytes }
        let large = largeFiles.map { files in
            Array((files + extraLarge).sorted { $0.sizeBytes > $1.sizeBytes }.prefix(max(files.count, 20)))
        }
        let complete = remaining.isEmpty && merged.allSatisfy { $0.scanStatus == .complete }
        return Analyze(
            path: path, overview: overview, scanStatus: complete ? .complete : scanStatus,
            totalBytes: totalBytes + extraBytes, totalFiles: totalFiles.map { $0 + extraFiles },
            entries: merged, largeFiles: large, unread: remaining)
    }
}
