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

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.length = MenuBarLabel.size.width + 8
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(togglePopover)
        }
        statusItem = item

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        stats.start()
        updates.start()
        observeLabel()

        #if DEBUG
        // `open Netdatabar.app --args -debugOpen main|insights|settings` for visual checks.
        if let mode = UserDefaults.standard.string(forKey: "debugOpen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
                showPopover(page: PopoverPage(rawValue: mode) ?? .main)
            }
        }
        #endif
    }

    /// Redraws the label image only when its text changes.
    private func observeLabel() {
        let stats = stats
        Task { [weak self] in
            for await (up, down) in Observations({ (stats.upText, stats.downText) }) {
                self?.statusItem?.button?.image = MenuBarLabel.image(up: up, down: down)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stats.saveToday()
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover(page: PopoverPage = .main) {
        guard let button = statusItem?.button else { return }
        stats.refreshDetails()
        // Built on open and released on close, so nothing renders while hidden.
        let host = NSHostingController(rootView: PopoverView(stats: stats, updates: updates, page: page))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        NSApp.activate()
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }
}
