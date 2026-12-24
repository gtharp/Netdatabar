import AppKit

/// Stacked ↑/↓ menu bar label, drawn as a small template image.
///
/// A SwiftUI view hosted in the status item works, but AppKit re-snapshots the
/// status item once per menu bar (every display), running a full SwiftUI layout
/// and render each time; that measured ~4% CPU at 1 Hz. A template image is
/// drawn with two string draws and simply copied to each menu bar, and the
/// system tints it for light/dark menu bars.
enum MenuBarLabel {
    // NSFont isn't Sendable, so it is created where needed rather than stored.
    private static var font: NSFont { .monospacedDigitSystemFont(ofSize: 9, weight: .medium) }
    private static let arrowGap: CGFloat = 3
    private static let arrowWidth = ceil(("↑" as NSString).size(withAttributes: [.font: font]).width)
    /// Fixed width from the widest possible value, so the item never jitters.
    static let size = NSSize(
        width: arrowWidth + arrowGap + ceil((Format.widestRate as NSString).size(withAttributes: [.font: font]).width),
        height: 22
    )

    static func image(up: String, down: String) -> NSImage {
        let image = NSImage(size: size, flipped: true) { rect in
            let font = font
            let right = NSMutableParagraphStyle()
            right.alignment = .right
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            let valueAttrs = attrs.merging([.paragraphStyle: right]) { $1 }
            let lineHeight = ceil(font.ascender - font.descender)
            let top = rect.midY - lineHeight + 0.5
            for (row, (arrow, value)) in [("↑", up), ("↓", down)].enumerated() {
                let y = top + CGFloat(row) * (lineHeight - 1)
                (arrow as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attrs)
                let valueRect = NSRect(x: arrowWidth + arrowGap, y: y,
                                       width: rect.width - arrowWidth - arrowGap, height: lineHeight)
                (value as NSString).draw(in: valueRect, withAttributes: valueAttrs)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Upload \(up), download \(down)"
        return image
    }
}
