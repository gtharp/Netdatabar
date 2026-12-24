import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let stats: NetStats
    @Bindable var settings: AppSettings
    var done: () -> Void

    @State private var loginStatus = LaunchAtLogin.status
    @State private var loginError: String?
    @State private var interfaces: [InterfaceInfo] = []
    @State private var names: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.headline)

            Form {
                Picker("Units", selection: $settings.unit) {
                    ForEach(RateUnit.allCases) { Text($0.title).tag($0) }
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
                Toggle("Launch at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: setLaunchAtLogin
                ))
                Toggle("Check for updates weekly", isOn: $settings.checkForUpdates)
            }
            .formStyle(.columns)

            if loginStatus == .requiresApproval {
                Button("Approve in System Settings…") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .onAppear(perform: loadInterfaces)
        .onChange(of: settings.interval) { stats.restartTimer() }
        .onChange(of: settings.unit) { stats.updateLabel() }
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
            .sorted { ($0.isVirtual ? 1 : 0, $0.name) < ($1.isVirtual ? 1 : 0, $1.name) }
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
