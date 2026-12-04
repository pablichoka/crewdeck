// window-watch: vigilante de ventanas visibles (lo usa check-quiet.sh).
//   window-watch <pid>   vigila al proceso <pid> y a todos sus descendientes cada 100 ms hasta que <pid> termina.
// Una ventana cuenta como «visible» si el servidor de ventanas la tiene en pantalla (kCGWindowIsOnscreen) y su
// rectángulo corta el de alguna pantalla activa. Imprime una línea por ventana (id, proceso, duración, rectángulo)
// y sale con 1 si hubo alguna, 0 si ninguna.
import CoreGraphics
import Darwin
import Foundation

func allPids() -> [pid_t] {
    var pids = [pid_t](repeating: 0, count: 8192)
    let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    return Array(pids.prefix(Int(max(n, 0)))).filter { $0 > 0 }
}

func parent(of pid: pid_t) -> pid_t? {
    var info = proc_bsdinfo()
    let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
    return size > 0 ? pid_t(info.pbi_ppid) : nil
}

func tree(root: pid_t) -> Set<pid_t> {
    let parents = Dictionary(uniqueKeysWithValues: allPids().compactMap { p in parent(of: p).map { (p, $0) } })
    var set: Set<pid_t> = [root]
    var grew = true
    while grew {
        grew = false
        for (p, pp) in parents where set.contains(pp) && !set.contains(p) {
            set.insert(p)
            grew = true
        }
    }
    return set
}

func displays() -> [CGRect] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &count)
    return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
}

struct Seen {
    var owner: String
    var rect: CGRect
    var first: Date
    var last: Date
    var samples: Int
}

guard CommandLine.arguments.count == 2, let root = pid_t(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("uso: window-watch <pid>\n".utf8))
    exit(2)
}
var seen: [Int: Seen] = [:]
var polls = 0
while kill(root, 0) == 0 {
    let mine = tree(root: root)
    let screens = displays()
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    let now = Date()
    for w in list {
        guard let pid = w[kCGWindowOwnerPID as String] as? Int, mine.contains(pid_t(pid)),
            let id = w[kCGWindowNumber as String] as? Int,
            let b = w[kCGWindowBounds as String] as? [String: Double]
        else { continue }
        let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        guard screens.contains(where: { $0.intersects(rect) }) else { continue }
        let owner = (w[kCGWindowOwnerName as String] as? String) ?? "?"
        var s = seen[id] ?? Seen(owner: owner, rect: rect, first: now, last: now, samples: 0)
        s.last = now
        s.samples += 1
        seen[id] = s
    }
    polls += 1
    usleep(100_000)
}
for (id, s) in seen.sorted(by: { $0.value.first < $1.value.first }) {
    let ms = Int(s.last.timeIntervalSince(s.first) * 1000) + 100
    print("VISIBLE id=\(id) proceso=\(s.owner) ~\(ms) ms (\(s.samples) muestras) rect=\(s.rect)")
}
print("window-watch: \(polls) muestras, \(seen.count) ventanas visibles distintas")
exit(seen.isEmpty ? 0 : 1)
