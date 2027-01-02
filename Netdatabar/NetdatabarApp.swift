import AppKit
import SwiftUI

@main
struct NetdatabarApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        // No windows; everything lives in the status item and its popover.
        Settings { EmptyView() }
    }
}

/// NSStatusItem + NSPopover glue. MenuBarExtra flattens its label to a single
/// line of text, so the stacked two-row label needs a status item.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let settings = AppSettings()
    private lazy var stats = NetStats(settings: settings, monitor: NetworkMonitor())
    private lazy var updates = UpdateChecker(settings: settings)
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var clickMonitor: Any?
    private var labelTask: Task<Void, Never>?
    private var closedAt: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: .leftMouseDown)
            button.setAccessibilityTitle("Netdatabar")
        }
        statusItem = item

        popover.behavior = .transient
        popover.animates = false
        popover.hasFullSizeContent = true // lets the Terminal background fill the arrow
        popover.delegate = self

        stats.start()
        updates.start()
        observeLabelAndTheme()

        #if DEBUG
        // `open Netdatabar.app --args -debugOpen main|insights|settings` for visual checks.
        if let mode = UserDefaults.standard.string(forKey: "debugOpen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
                showPopover(page: PopoverPage(rawValue: mode) ?? .main)
            }
        }
        #endif
    }

    /// Redraws the label image only when its text or the theme changes, and keeps
    /// the popover's appearance in sync without accumulating per-open observers.
    private func observeLabelAndTheme() {
        let stats = stats, settings = settings
        labelTask = Task { [weak self] in
            for await (up, down, theme) in Observations({ (stats.upText, stats.downText, settings.theme) }) {
                guard let self, let item = self.statusItem else { return }
                let length = MenuBarLabel.size(theme).width + 8
                if item.length != length { item.length = length }
                item.button?.image = MenuBarLabel.image(up: up, down: down, theme: theme)
                self.applyPopoverAppearance(theme)
            }
        }
    }

    /// Terminal is always dark, so AppKit's controls and the popover frame must be too.
    private func applyPopoverAppearance(_ theme: Theme) {
        popover.appearance = theme == .terminal ? NSAppearance(named: .darkAqua) : nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        if popover.isShown { popover.close() }
        NettopReader.terminateAll()
        labelTask?.cancel()
        labelTask = nil
        stats.saveToday(force: true)
        stats.stop()
        updates.stop()
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if ProcessInfo.processInfo.systemUptime - closedAt > 0.3 {
            // Otherwise this same click just closed the popover: don't reopen it.
            showPopover()
        }
    }

    private func showPopover(page: PopoverPage = .main) {
        guard let button = statusItem?.button else { return }
        if popover.isShown { popover.close() }
        stats.setPopoverOpen(true)
        // Built on open and released on close, so nothing renders while hidden.
        let host = NSHostingController(rootView: PopoverView(stats: stats, updates: updates, page: page))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        applyPopoverAppearance(settings.theme)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        NSApp.activate()
        closeOnOutsideClick()
    }

    /// `.transient` alone can leave the popover open on an outside click after a settings
    /// menu was used. Sees only clicks in other apps, and only while the popover is open.
    private func closeOnOutsideClick() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.popover.close() }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        stats.setPopoverOpen(false)
        closedAt = ProcessInfo.processInfo.systemUptime
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }
}
