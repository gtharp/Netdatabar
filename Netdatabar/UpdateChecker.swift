import AppKit
import Observation
import UserNotifications

/// Asks GitHub once a week whether a newer release exists. If so, posts a
/// notification that opens the download page. Nothing is installed automatically.
@MainActor @Observable
final class UpdateChecker: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let downloadPage = URL(string: "https://github.com/gtharp/Netdatabar/releases/latest")!
    private static let feed = URL(string: "https://api.github.com/repos/gtharp/Netdatabar/releases/latest")!
    private static let week: TimeInterval = 7 * 86_400

    /// The newer version on offer, or nil when up to date.
    private(set) var availableVersion: String?

    enum ManualCheck { case idle, checking, done, failed }
    /// Progress of a check started from settings.
    private(set) var manualCheck = ManualCheck.idle

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored let currentVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        // Keep the popover link across relaunches, until the update is installed.
        if let saved = defaults.string(forKey: "latestVersion"), Self.isNewer(saved, than: currentVersion) {
            availableVersion = saved
        }
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkIfDue()
                // Wake a few times a day so sleep, relaunches or being offline
                // only delay a check. The request itself is still weekly.
                try? await Task.sleep(for: .seconds(6 * 3600), tolerance: .seconds(1800))
            }
        }
    }

    private func checkIfDue() async {
        guard settings.checkForUpdates else { return }
        if let last = defaults.object(forKey: "lastUpdateCheck") as? Date {
            let age = Date.now.timeIntervalSince(last)
            // A negative age means the clock was set back: check again.
            guard age < 0 || age >= Self.week else { return }
        }
        guard await check() else { return }
        if let availableVersion { await notify(version: availableVersion) }
    }

    /// Checks right away, even when weekly checks are off. Settings shows the
    /// result, so no notification is posted.
    func checkNow() async {
        guard manualCheck != .checking else { return }
        manualCheck = .checking
        manualCheck = await check() ? .done : .failed
    }

    func clearManualCheck() {
        if manualCheck != .checking { manualCheck = .idle }
    }

    /// Returns false if GitHub couldn't be reached. The date isn't saved then,
    /// so the next wake tries again.
    private func check() async -> Bool {
        guard let latest = await Self.fetchLatestVersion() else { return false }
        defaults.set(Date.now, forKey: "lastUpdateCheck")
        defaults.set(latest, forKey: "latestVersion")
        availableVersion = Self.isNewer(latest, than: currentVersion) ? latest : nil
        return true
    }

    private struct Release: Decodable { let tag_name: String }

    nonisolated private static func fetchLatestVersion() async -> String? {
        var request = URLRequest(url: await feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let tag = try? JSONDecoder().decode(Release.self, from: data).tag_name else { return nil }
        return version(fromTag: tag)
    }

    /// "v1.2" or "1.2" → "1.2"; nil for anything that isn't dotted numbers.
    nonisolated static func version(fromTag tag: String) -> String? {
        let text = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.allSatisfy { Int($0) != nil } ? text : nil
    }

    /// Compares number by number, so 1.10 > 1.9 and 1.0.0 == 1.0.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    // MARK: - Notification

    /// Permission is requested only once there is something to say. If it's
    /// declined, the link in the popover still shows.
    private func notify(version: String) async {
        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        guard granted == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Netdatabar \(version) is available"
        content.body = "Click to open the download page."
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "update", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        _ = await MainActor.run { NSWorkspace.shared.open(Self.downloadPage) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list] }
}
