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

    fileprivate static let green = Color(red: 0.2, green: 1, blue: 0.4)
    fileprivate static let dimGreen = Color(red: 0.14, green: 0.72, blue: 0.3)
    private static let amber = Color(red: 1, green: 0.69, blue: 0)
}

extension View {
    /// Terminal: green on pure black in a monospaced font, whatever the system appearance.
    @ViewBuilder func themed(_ theme: Theme) -> some View {
        switch theme {
        case .standard:
            self
        case .terminal:
            fontDesign(.monospaced)
                .foregroundStyle(Theme.green)
                .tint(Theme.dimGreen)
                .background { Color.black.ignoresSafeArea() }
        }
    }
}
