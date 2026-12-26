import AppKit
import SwiftUI

/// Stacked ↑/↓ menu bar label, drawn as a small image.
///
/// A SwiftUI view hosted in the status item works, but AppKit re-snapshots the
/// status item once per menu bar (every display), running a full SwiftUI layout
/// and render each time; that measured ~4% CPU at 1 Hz. An image is drawn with
/// a few string draws and simply copied to each menu bar.
///
/// Standard is a template image, which the system tints for light/dark menu bars.
/// Terminal is monospaced with amber upload and green download; its colors pick a
/// darker shade on light menu bars, so it stays readable.
enum MenuBarLabel {
    private static let arrowGap: CGFloat = 3

    /// A theme's font and measurements, created once and kept for the life of the app.
    ///
    /// Don't create the font per draw. AppKit shares system fonts and frees them with their
    /// last user, so a font that comes and goes on every redraw can be freed while another
    /// thread (SwiftUI drawing text, say) looks it up. CoreText then throws "attempt to insert
    /// nil object" and the app crashes, as 1.6 did.
    private struct Style {
        let font: NSFont
        let valueX: CGFloat
        let size: NSSize

        init(_ font: NSFont) {
            self.font = font
            valueX = width("↑", font) + arrowGap
            size = NSSize(width: valueX + width(Format.widestRate, font), height: 22)
        }
    }

    // NSFont isn't marked Sendable, but it is immutable.
    nonisolated(unsafe) private static let standard = Style(.monospacedDigitSystemFont(ofSize: 9, weight: .medium))
    nonisolated(unsafe) private static let terminal = Style(.monospacedSystemFont(ofSize: 9, weight: .semibold))

    private static func style(_ theme: Theme) -> Style { theme == .terminal ? terminal : standard }

    private static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Fixed width from the widest possible value, so the item never jitters.
    static func size(_ theme: Theme) -> NSSize { style(theme).size }

    static func image(up: String, down: String, theme: Theme) -> NSImage {
        let image = NSImage(size: size(theme), flipped: true) { rect in
            let font = style(theme).font, valueX = style(theme).valueX
            let right = NSMutableParagraphStyle()
            right.alignment = .right
            let lineHeight = ceil(font.ascender - font.descender)
            let top = rect.midY - lineHeight + 0.5
            let rows = [("↑", up, theme == .terminal ? amber : .black),
                        ("↓", down, theme == .terminal ? green : .black)]
            for (row, (arrow, value, color)) in rows.enumerated() {
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                let y = top + CGFloat(row) * (lineHeight - 1)
                (arrow as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attrs)
                (value as NSString).draw(in: NSRect(x: valueX, y: y, width: rect.width - valueX, height: lineHeight),
                                         withAttributes: attrs.merging([.paragraphStyle: right]) { $1 })
            }
            return true
        }
        image.isTemplate = theme == .standard
        image.accessibilityDescription = "Upload \(up), download \(down)"
        return image
    }

    // MARK: - Terminal colors

    private static var green: NSColor {
        adaptive(dark: NSColor(Theme.green), light: NSColor(srgbRed: 0, green: 0.4, blue: 0.15, alpha: 1))
    }

    private static var amber: NSColor {
        adaptive(dark: NSColor(Theme.amber), light: NSColor(srgbRed: 0.56, green: 0.32, blue: 0, alpha: 1))
    }

    /// Resolved each time the image is drawn, for the menu bar it is drawn in.
    private static func adaptive(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}
