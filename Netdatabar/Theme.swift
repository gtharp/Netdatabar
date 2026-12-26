import SwiftUI

/// Popover look. The menu bar label always follows the system, so it stays readable.
enum Theme: String, CaseIterable, Identifiable, Sendable {
    case standard, terminal
    var id: Self { self }
    var title: String { self == .standard ? "Standard" : "Terminal" }

    var down: Color { self == .standard ? .blue : Self.green }
    var up: Color { self == .standard ? .orange : Self.amber }

    /// For captions and graph labels.
    var secondary: Color { self == .standard ? .secondary : Self.dimGreen }

    // Terminal only.
    static let green = Color(red: 0.224, green: 1, blue: 0.447)
    static let amber = Color(red: 1, green: 0.749, blue: 0.196)
    static let dimGreen = Color(red: 0.443, green: 0.592, blue: 0.478)
    static let faintGreen = Color(red: 0.16, green: 0.27, blue: 0.184)
    fileprivate static let controlGreen = Color(red: 0.122, green: 0.682, blue: 0.314)
    fileprivate static let nearBlack = Color(red: 0.012, green: 0.02, blue: 0.016)
}

extension View {
    /// Terminal: green on near-black in a monospaced font with faint scanlines, whatever the
    /// system appearance.
    @ViewBuilder func themed(_ theme: Theme) -> some View {
        switch theme {
        case .standard:
            self
        case .terminal:
            fontDesign(.monospaced)
                .foregroundStyle(Theme.green)
                .tint(Theme.controlGreen)
                .background { Theme.nearBlack.ignoresSafeArea() }
                .overlay { Scanlines().ignoresSafeArea() }
        }
    }

    /// Soft phosphor bloom for Terminal text and graphs.
    func phosphor(_ color: Color = Theme.green, radius: CGFloat = 5) -> some View {
        shadow(color: color.opacity(0.35), radius: radius)
    }
}

/// Static, so it costs nothing per tick.
private struct Scanlines: View {
    var body: some View {
        Canvas { context, size in
            var lines = Path()
            for y in stride(from: 0, to: size.height, by: 3) {
                lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
            }
            context.fill(lines, with: .color(.black.opacity(0.2)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
