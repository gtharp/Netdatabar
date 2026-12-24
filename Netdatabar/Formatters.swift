import Foundation

enum RateUnit: String, CaseIterable, Identifiable, Sendable {
    case bytes, bits
    var id: Self { self }
    var title: String { self == .bytes ? "Bytes (KB/s)" : "Bits (Mb/s)" }
}

enum Format {
    /// Compact, auto-scaling rate: "0 B/s", "4.3 KB/s", "87 KB/s", "1.2 MB/s".
    /// Never more than three digits, so the menu bar width stays fixed.
    static func rate(_ bytesPerSecond: Double, unit: RateUnit) -> String {
        let symbol = unit == .bits ? "b" : "B"
        var value = max(0, unit == .bits ? bytesPerSecond * 8 : bytesPerSecond)
        let prefixes = ["", "K", "M", "G", "T"]
        var i = 0
        while value >= 999.5, i < prefixes.count - 1 {
            value /= 1000
            i += 1
        }
        let number = (i > 0 && value < 9.95) ? String(format: "%.1f", value) : String(format: "%.0f", value)
        return "\(number) \(prefixes[i])\(symbol)/s"
    }

    /// Widest string `rate` can produce; used to reserve a fixed label width.
    static let widestRate = "888 MB/s"

    static func total(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .file))
    }
}
