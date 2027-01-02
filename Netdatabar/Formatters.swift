import Foundation

enum RateUnit: String, CaseIterable, Identifiable, Sendable {
    case bytes, bits
    var id: Self { self }
    var title: String { self == .bytes ? "Bytes (KB/s)" : "Bits (Mb/s)" }
}

enum Format {
    private static let prefixes = ["", "K", "M", "G", "T"]
    private static let zeroBytes = "0 B/s"
    private static let zeroBits = "0 b/s"

    /// Compact, auto-scaling rate: "0 B/s", "4.3 KB/s", "87 KB/s", "1.2 MB/s".
    /// Never more than three digits, so the menu bar width stays fixed.
    static func rate(_ bytesPerSecond: Double, unit: RateUnit) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0 else {
            return unit == .bits ? zeroBits : zeroBytes
        }
        let symbol = unit == .bits ? "b" : "B"
        var value = unit == .bits ? bytesPerSecond * 8 : bytesPerSecond
        var i = 0
        while value >= 999.5, i < prefixes.count - 1 {
            value /= 1000
            i += 1
        }
        if i > 0, value < 9.95 {
            let tenths = Int((value * 10).rounded())
            return "\(tenths / 10).\(tenths % 10) \(prefixes[i])\(symbol)/s"
        }
        let whole = value >= Double(Int.max) ? Int.max : Int(value.rounded())
        if whole == 0, i == 0 {
            return unit == .bits ? zeroBits : zeroBytes
        }
        return "\(whole) \(prefixes[i])\(symbol)/s"
    }

    /// Widest string `rate` can produce; used to reserve a fixed label width.
    static let widestRate = "888 MB/s"

    static func total(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .file))
    }
}
