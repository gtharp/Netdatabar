import Foundation
import Observation
import ServiceManagement

/// User preferences, persisted in UserDefaults.
@MainActor @Observable
final class AppSettings {
    static let intervals: [Double] = [0.5, 1, 2, 5, 10]

    var unit: RateUnit { didSet { defaults.set(unit.rawValue, forKey: "unit") } }
    var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    var interval: Double { didSet { defaults.set(interval, forKey: "interval") } }
    /// BSD interface name, or "" for Auto (primary physical interface).
    var interfaceName: String { didSet { defaults.set(interfaceName, forKey: "interface") } }
    /// Graph window in seconds: 60 or 300.
    var chartSpan: Int { didSet { defaults.set(chartSpan, forKey: "chartSpan") } }
    var checkForUpdates: Bool { didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates") } }
    /// Show the live Top Apps list (`nettop`) when the popover is open.
    var showTopApps: Bool { didSet { defaults.set(showTopApps, forKey: "showTopApps") } }
    /// Minimize CPU, wakeups, and menu bar redraws for ultra-light 24/7 operation.
    var ultraLightMode: Bool { didSet { defaults.set(ultraLightMode, forKey: "ultraLightMode") } }

    @ObservationIgnored private let defaults = UserDefaults.standard

    init() {
        unit = RateUnit(rawValue: defaults.string(forKey: "unit") ?? "") ?? .bytes
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .standard
        let saved = defaults.double(forKey: "interval")
        interval = Self.intervals.contains(saved) ? saved : 1
        interfaceName = defaults.string(forKey: "interface") ?? ""
        chartSpan = defaults.integer(forKey: "chartSpan") == 300 ? 300 : 60
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        showTopApps = defaults.object(forKey: "showTopApps") as? Bool ?? true
        ultraLightMode = defaults.object(forKey: "ultraLightMode") as? Bool ?? false
    }
}

/// Launch at login via SMAppService (macOS 13+ login item API).
enum LaunchAtLogin {
    @MainActor static var status: SMAppService.Status { SMAppService.mainApp.status }

    @MainActor static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
