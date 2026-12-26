import SwiftUI

/// Look of the popover and the menu bar label.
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
    static let dimGreen = Color(red: 0.53, green: 0.72, blue: 0.58)
    static let faintGreen = Color(red: 0.16, green: 0.27, blue: 0.184)
    fileprivate static let controlGreen = Color(red: 0.122, green: 0.682, blue: 0.314)
    fileprivate static let nearBlack = Color(red: 0.012, green: 0.02, blue: 0.016)
}

extension View {
    /// Terminal: green on near-black in a monospaced font, whatever the system appearance.
    @ViewBuilder func themed(_ theme: Theme) -> some View {
        switch theme {
        case .standard:
            self
        case .terminal:
            fontDesign(.monospaced)
                .foregroundStyle(Theme.green)
                .tint(Theme.controlGreen)
                .background { Theme.nearBlack.ignoresSafeArea() }
        }
    }
}
