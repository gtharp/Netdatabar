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

    /// A theme's font, colors, attribute dictionaries, and measurements, created once
    /// and kept for the life of the app.
    ///
    /// Don't create the font per draw. AppKit shares system fonts and frees them with their
    /// last user, so a font that comes and goes on every redraw can be freed while another
    /// thread (SwiftUI drawing text, say) looks it up. CoreText then throws "attempt to insert
    /// nil object" and the app crashes, as 1.6 did.
    private struct Style {
        let valueX: CGFloat
        let size: NSSize
        let lineHeight: CGFloat
        let upArrowAttrs: [NSAttributedString.Key: Any]
        let upValueAttrs: [NSAttributedString.Key: Any]
        let downArrowAttrs: [NSAttributedString.Key: Any]
        let downValueAttrs: [NSAttributedString.Key: Any]

        init(font: NSFont, upColor: NSColor, downColor: NSColor, rightAlign: NSParagraphStyle) {
            valueX = width("↑", font) + arrowGap
            size = NSSize(width: valueX + width(Format.widestRate, font), height: 22)
            lineHeight = ceil(font.ascender - font.descender)
            upArrowAttrs = [.font: font, .foregroundColor: upColor]
            upValueAttrs = [.font: font, .foregroundColor: upColor, .paragraphStyle: rightAlign]
            downArrowAttrs = [.font: font, .foregroundColor: downColor]
            downValueAttrs = [.font: font, .foregroundColor: downColor, .paragraphStyle: rightAlign]
        }
    }

    nonisolated(unsafe) private static let rightAlign: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        return (style.copy() as? NSParagraphStyle) ?? style
    }()

    // Dynamic NSColors resolved per menu bar appearance, allocated once for the app lifetime.
    private static let green = adaptive(
        dark: NSColor(Theme.green),
        light: NSColor(srgbRed: 0, green: 0.4, blue: 0.15, alpha: 1)
    )
    private static let amber = adaptive(
        dark: NSColor(Theme.amber),
        light: NSColor(srgbRed: 0.56, green: 0.32, blue: 0, alpha: 1)
    )

    // NSFont / NSColor / NSParagraphStyle aren't marked Sendable, but these instances are immutable.
    nonisolated(unsafe) private static let standard = Style(
        font: .monospacedDigitSystemFont(ofSize: 9, weight: .medium),
        upColor: .black,
        downColor: .black,
        rightAlign: rightAlign
    )
    nonisolated(unsafe) private static let terminal = Style(
        font: .monospacedSystemFont(ofSize: 9, weight: .semibold),
        upColor: amber,
        downColor: green,
        rightAlign: rightAlign
    )

    private static func style(_ theme: Theme) -> Style { theme == .terminal ? terminal : standard }

    private static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Fixed width from the widest possible value, so the item never jitters.
    static func size(_ theme: Theme) -> NSSize { style(theme).size }

    static func image(up: String, down: String, theme: Theme) -> NSImage {
        let s = style(theme)
        let image = NSImage(size: s.size, flipped: true) { rect in
            let top = rect.midY - s.lineHeight + 0.5
            let valueWidth = rect.width - s.valueX

            let y0 = top
            ("↑" as NSString).draw(at: NSPoint(x: 0, y: y0), withAttributes: s.upArrowAttrs)
            (up as NSString).draw(in: NSRect(x: s.valueX, y: y0, width: valueWidth, height: s.lineHeight),
                                  withAttributes: s.upValueAttrs)

            let y1 = top + s.lineHeight - 1
            ("↓" as NSString).draw(at: NSPoint(x: 0, y: y1), withAttributes: s.downArrowAttrs)
            (down as NSString).draw(in: NSRect(x: s.valueX, y: y1, width: valueWidth, height: s.lineHeight),
                                    withAttributes: s.downValueAttrs)
            return true
        }
        image.isTemplate = theme == .standard
        image.accessibilityDescription = "Upload \(up), download \(down)"
        return image
    }

    /// Resolved each time the image is drawn, for the menu bar it is drawn in.
    private static func adaptive(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}
