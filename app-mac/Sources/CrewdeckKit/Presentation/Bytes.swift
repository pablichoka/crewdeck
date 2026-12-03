import Foundation

/// Tamaños como Finder (I-11): base 1000, coma decimal («4,2 MB», «218 kB», «0 bytes»).
/// Se calcula a mano: `ByteCountFormatter` depende del idioma del sistema y las pruebas no.
public enum Bytes {
    private static let units = ["kB", "MB", "GB", "TB", "PB"]

    public static func format(_ bytes: Int) -> String {
        let n = max(bytes, 0)
        if n < 1000 { return n == 1 ? "1 byte" : "\(n) bytes" }
        var value = Double(n) / 1000
        var unit = 0
        while true {
            // kB sin decimales; MB y superiores con uno (se quita «,0»).
            let rounded = unit == 0 ? value.rounded() : (value * 10).rounded() / 10
            if rounded >= 1000, unit < units.count - 1 {
                value = rounded / 1000
                unit += 1
                continue
            }
            return text(rounded, decimals: unit == 0 ? 0 : 1) + " " + units[unit]
        }
    }

    private static func text(_ value: Double, decimals: Int) -> String {
        if decimals == 0 || value == value.rounded() { return String(Int(value)) }
        return String(format: "%.\(decimals)f", value).replacingOccurrences(of: ".", with: ",")
    }
}
