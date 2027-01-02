import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let stats: NetStats
    let updates: UpdateChecker
    @Bindable var settings: AppSettings
    var done: () -> Void

    @State private var loginStatus = LaunchAtLogin.status
    @State private var loginError: String?
    @State private var interfaces: [InterfaceInfo] = []
    @State private var names: [String: String] = [:]

    private var theme: Theme { settings.theme }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.headline)

            Form {
                Picker("Units", selection: $settings.unit) {
                    ForEach(RateUnit.allCases) { Text($0.title).tag($0) }
                }
                Picker("Theme", selection: $settings.theme) {
                    ForEach(Theme.allCases) { Text($0.title).tag($0) }
                }
                Picker("Refresh", selection: $settings.interval) {
                    ForEach(AppSettings.intervals, id: \.self) { s in
                        Text(s < 1 ? "\(s.formatted()) s" : "\(Int(s)) s").tag(s)
                    }
                }
                Picker("Interface", selection: $settings.interfaceName) {
                    Text("Auto (primary)").tag("")
                    ForEach(interfaces) { iface in
                        Text(title(for: iface)).tag(iface.name)
                    }
                    // Keep a saved choice visible even if it is currently gone.
                    if !settings.interfaceName.isEmpty,
                       !interfaces.contains(where: { $0.name == settings.interfaceName }) {
                        Text("\(settings.interfaceName) (unavailable)").tag(settings.interfaceName)
                    }
                }
                checkbox("Ultra-light mode", isOn: $settings.ultraLightMode)
                checkbox("Show top apps", isOn: $settings.showTopApps)
                    .disabled(stats.isUltraLightActive)
                    .opacity(stats.isUltraLightActive ? 0.5 : 1)
                checkbox("Launch at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: setLaunchAtLogin
                ))
                checkbox("Weekly update check", isOn: $settings.checkForUpdates)
            }
            .formStyle(.columns)

            if stats.isUltraLightActive {
                Text(ultraLightNote)
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if loginStatus == .requiresApproval {
                Button("Approve in System Settings…") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.red)
            }

            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Version \(updates.currentVersion)")
                    updateStatus.font(.caption)
                }
                Spacer()
                Button("Check Now") { Task { await updates.checkNow() } }
                    .disabled(updates.manualCheck == .checking)
            }

            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            loadInterfaces()
            updates.clearManualCheck()
            loginStatus = LaunchAtLogin.status
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = LaunchAtLogin.status
        }
        .onChange(of: settings.interval) { stats.scheduleSampling() }
        .onChange(of: settings.unit) { stats.updateLabel() }
        .onChange(of: settings.interfaceName) { stats.interfaceSelectionChanged() }
        .onChange(of: settings.ultraLightMode) { stats.efficiencyChanged() }
        .onChange(of: settings.checkForUpdates) { updates.syncSchedule() }
    }

    private var ultraLightNote: String {
        let interval = Int(stats.effectiveInterval)
        if !settings.ultraLightMode && stats.isSystemLowPowerMode {
            return "macOS Low Power Mode is on: sampling every \(interval) s, idle menu bar quiet, top apps paused."
        }
        return "Samples every \(interval) s with coalesced wakeups, quiet idle menu bar, no background chart or top apps."
    }

    /// Under Terminal, an empty box would take the green text color as its fill and look checked.
    @ViewBuilder private func checkbox(_ title: String, isOn: Binding<Bool>) -> some View {
        if theme == .terminal {
            Toggle(isOn: isOn) { Text(title).foregroundStyle(theme.down) }
                .foregroundStyle(Color(white: 0.25))
        } else {
            Toggle(title, isOn: isOn)
        }
    }

    @ViewBuilder private var updateStatus: some View {
        switch updates.manualCheck {
        case .checking: Text("Checking for updates…").foregroundStyle(theme.secondary)
        case .failed: Text("Couldn’t check for updates").foregroundStyle(theme.secondary)
        case .idle, .done:
            if let version = updates.availableVersion {
                Link("Download version \(version)", destination: UpdateChecker.downloadPage)
            } else if updates.manualCheck == .done {
                Text("Up to date").foregroundStyle(theme.secondary)
            }
        }
    }

    private func title(for iface: InterfaceInfo) -> String {
        if let name = names[iface.name] { return "\(name) (\(iface.name))" }
        return iface.name
    }

    /// Physical interfaces first, then virtual ones (VPN, bridges…); loopback last.
    private func loadInterfaces() {
        names = NetworkMonitor.displayNames()
        interfaces = CounterReader.allInterfaces()
            .filter(\.isUp)
            .sorted { ($0.isLoopback ? 2 : $0.isVirtual ? 1 : 0, $0.name) < ($1.isLoopback ? 2 : $1.isVirtual ? 1 : 0, $1.name) }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            try LaunchAtLogin.set(enabled)
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = LaunchAtLogin.status
    }
}
