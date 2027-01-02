import AppKit
import Foundation
import Observation

/// One point on the graph.
struct RateSample: Identifiable, Sendable {
    let time: Date
    let down: Double
    let up: Double
    var id: Date { time }
}

/// The app's single source of truth: one timer, counter deltas, rates, totals.
@MainActor @Observable
final class NetStats {
    /// Menu bar rates below 1 KB/s display as 0 in Ultra-light mode so idle keepalives
    /// don't trigger AppKit menu bar redraws across displays.
    static let ultraLightIdleFloor: Double = 1_000
    /// Minimum refresh interval (seconds) when Ultra-light mode is active.
    static let ultraLightMinInterval: Double = 5

    // Menu bar strings. Assigned only when they change, so the label view
    // re-renders only when the visible text actually changes.
    private(set) var upText = Format.rate(0, unit: .bytes)
    private(set) var downText = Format.rate(0, unit: .bytes)

    // Popover values.
    private(set) var down: Double = 0
    private(set) var up: Double = 0
    private(set) var history: [RateSample] = []
    private(set) var sessionDown: UInt64 = 0
    private(set) var sessionUp: UInt64 = 0
    private(set) var todayDown: UInt64 = 0
    private(set) var todayUp: UInt64 = 0
    private(set) var todayHours = [UInt64](repeating: 0, count: 24)
    private(set) var usage = UsageHistory()
    private(set) var interfaceName: String?
    private(set) var interfaceTitle: String?
    private(set) var localIP: String?
    private(set) var activeIndex: UInt32 = 0
    private(set) var isSystemLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

    let startedAt = Date.now
    let settings: AppSettings
    let monitor: NetworkMonitor

    /// Effective Ultra-light state: either user-selected or macOS Battery Low Power Mode.
    var isUltraLightActive: Bool { settings.ultraLightMode || isSystemLowPowerMode }

    /// Effective sampling interval in seconds.
    var effectiveInterval: Double {
        isUltraLightActive ? max(settings.interval, Self.ultraLightMinInterval) : settings.interval
    }

    /// Whether the live Top Apps list (`nettop`) should run when the popover is open.
    var shouldShowTopApps: Bool { settings.showTopApps && !isUltraLightActive }

    @ObservationIgnored private var started = false
    @ObservationIgnored private var isPopoverOpen = false
    @ObservationIgnored private var isDisplayAsleep = false
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var powerObserver: NSObjectProtocol?
    @ObservationIgnored private var counterReader = CounterReader()
    @ObservationIgnored private var previous: ByteCounters?
    @ObservationIgnored private var previousTime: ContinuousClock.Instant?
    @ObservationIgnored private var seenGeneration = -1
    @ObservationIgnored private var nextMidnight = Date.distantPast
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var isDirty = false
    /// Hour of the previous sample, which is when the next delta starts.
    @ObservationIgnored private var sampleHour = Calendar.current.component(.hour, from: .now)
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let encoder = JSONEncoder()

    init(settings: AppSettings, monitor: NetworkMonitor) {
        self.settings = settings
        self.monitor = monitor
        loadToday()
    }

    /// The samples inside the graph window the user picked.
    var visibleHistory: [RateSample] {
        guard let now = history.last?.time else { return [] }
        let span = TimeInterval(settings.chartSpan)
        return history.filter { now.timeIntervalSince($0.time) <= span }
    }

    // MARK: - Lifecycle & Timer

    func start() {
        guard !started else { return }
        started = true
        monitor.start()
        observeNetworkChanges()
        scheduleSampling()

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.saveToday() }
            },
            // Nobody can see the menu bar while the displays sleep: stop high-frequency ticking.
            // Kernel counters keep running, so the first delta after wake covers the gap.
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isDisplayAsleep = true
                    self?.pauseForScreenSleep()
                }
            },
            workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isDisplayAsleep = false
                    self?.scheduleSampling()
                }
            },
        ]

        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                guard lowPower != self.isSystemLowPowerMode else { return }
                self.isSystemLowPowerMode = lowPower
                self.efficiencyChanged()
            }
        }
    }

    func stop() {
        guard started else { return }
        started = false
        timerTask?.cancel()
        timerTask = nil
        monitorTask?.cancel()
        monitorTask = nil
        monitor.stop()
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { workspace.removeObserver(observer) }
        workspaceObservers.removeAll()
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
            self.powerObserver = nil
        }
    }

    func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
        if open {
            resolveInterface()
            refreshDetails()
            if !isDisplayAsleep {
                scheduleSampling()
            }
        } else if !isDisplayAsleep, activeIndex == 0 {
            // While offline with the popover closed, avoid waking up on a short timer.
            scheduleOfflineWait()
        }
    }

    func efficiencyChanged() {
        updateLabel()
        if !isDisplayAsleep {
            scheduleSampling()
        }
    }

    func interfaceSelectionChanged() {
        resolveInterface()
        if isPopoverOpen { refreshDetails() }
        if !isDisplayAsleep {
            scheduleSampling()
        }
    }

    private func observeNetworkChanges() {
        let monitor = monitor
        monitorTask = Task { [weak self] in
            for await _ in Observations({ monitor.generation }) {
                guard let self else { return }
                self.resolveInterface()
                if !self.isDisplayAsleep {
                    self.scheduleSampling()
                }
            }
        }
    }

    private func pauseForScreenSleep() {
        timerTask?.cancel()
        saveToday()
        // Still sample at the top of each hour, so traffic lands on the right hour and day.
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                let wait = Calendar.current.dateInterval(of: .hour, for: .now)?.end.timeIntervalSinceNow ?? 3600
                try? await Task.sleep(for: .seconds(max(1, wait + 1)), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                self.tick(now: ContinuousClock().now)
            }
        }
    }

    /// While completely offline and hidden, sleep until midnight so day rollover still runs
    /// with virtually zero CPU wakeups. `observeNetworkChanges` wakes immediately on reconnect.
    private func scheduleOfflineWait() {
        timerTask?.cancel()
        down = 0
        up = 0
        updateLabel()
        saveToday()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wait = max(60, self.nextMidnight.timeIntervalSinceNow + 1)
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(60), clock: .continuous)
                guard !Task.isCancelled else { return }
                self.rollOverIfNeeded()
            }
        }
    }

    /// Picks the right timer strategy for the current state.
    func scheduleSampling() {
        guard !isDisplayAsleep else { return }
        resolveInterface()
        if activeIndex == 0 && !isPopoverOpen {
            scheduleOfflineWait()
            return
        }
        restartTimer()
    }

    /// One lightweight loop. The tolerance lets the system coalesce wakeups.
    func restartTimer() {
        timerTask?.cancel()
        let seconds = effectiveInterval
        let interval = Duration.milliseconds(Int(seconds * 1000))
        let tolerance = isUltraLightActive ? interval / 4 : interval / 10
        timerTask = Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                next += interval
                if next < clock.now { next = clock.now + interval } // woke from sleep: don't burst
                try? await clock.sleep(until: next, tolerance: tolerance)
                guard !Task.isCancelled, let self else { return }
                self.tick(now: clock.now)
            }
        }
    }

    // MARK: - Sampling

    private func tick(now: ContinuousClock.Instant) {
        resolveInterface()

        let current = counterReader.counters(index: activeIndex)
        var deltaDown: UInt64 = 0, deltaUp: UInt64 = 0
        var seconds = effectiveInterval

        if let current, let previous, let previousTime {
            seconds = max(0.001, (now - previousTime) / .seconds(1))
            // Drop impossible jumps (counter reset, interface re-created) instead of spiking.
            let maxBytes = 12_500_000_000 * seconds // 100 Gbit/s
            let ceiling = maxBytes >= Double(UInt64.max) ? UInt64.max : UInt64(maxBytes)
            if current.received >= previous.received { deltaDown = current.received - previous.received }
            if current.sent >= previous.sent { deltaUp = current.sent - previous.sent }
            if deltaDown > ceiling { deltaDown = 0 }
            if deltaUp > ceiling { deltaUp = 0 }
        }
        previous = current
        previousTime = current == nil ? nil : now

        if deltaDown > 0 || deltaUp > 0 {
            sessionDown &+= deltaDown
            sessionUp &+= deltaUp
            todayDown &+= deltaDown
            todayUp &+= deltaUp
            todayHours[sampleHour] &+= deltaDown &+ deltaUp
            isDirty = true
        }
        // After adding the delta: it was measured since the last tick, so it belongs to the old hour and day.
        let nowWall = Date.now
        sampleHour = Calendar.current.component(.hour, from: nowWall)
        rollOverIfNeeded(now: nowWall)

        down = Double(deltaDown) / seconds
        up = Double(deltaUp) / seconds
        updateLabel()

        // In Ultra-light mode, skip recording graph samples while the popover is hidden.
        if !isUltraLightActive || isPopoverOpen {
            history.append(RateSample(time: nowWall, down: down, up: up))
            let capacity = Int(300 / max(0.5, effectiveInterval)) + 2
            if history.count > capacity + 30 {
                history.removeFirst(history.count - capacity)
            }
        }

        if isDirty, nowWall.timeIntervalSince(lastSave) > 120 {
            saveToday()
        }
    }

    func updateLabel() {
        let shownUp = isUltraLightActive && up < Self.ultraLightIdleFloor ? 0 : up
        let shownDown = isUltraLightActive && down < Self.ultraLightIdleFloor ? 0 : down
        let u = Format.rate(shownUp, unit: settings.unit)
        let d = Format.rate(shownDown, unit: settings.unit)
        if u != upText { upText = u }
        if d != downText { downText = d }
    }

    /// Picks the interface to read: the user's choice, or the primary physical one.
    /// Resets the delta baseline when the interface or its kernel index changes so a switch never spikes.
    private func resolveInterface() {
        let wanted = settings.interfaceName.isEmpty ? monitor.primaryName : settings.interfaceName
        guard wanted != interfaceName || monitor.generation != seenGeneration else { return }
        seenGeneration = monitor.generation
        let newIndex = wanted.map { if_nametoindex($0) } ?? 0
        if wanted != interfaceName || newIndex != activeIndex {
            interfaceName = wanted
            activeIndex = newIndex
            previous = nil
            previousTime = nil
        }
        // Only query SystemConfiguration / getifaddrs while the popover is visible.
        if isPopoverOpen {
            refreshDetails()
        }
    }

    /// Interface title and IP. Runs on popover open and network changes while open.
    func refreshDetails() {
        guard let name = interfaceName else {
            interfaceTitle = nil
            localIP = nil
            return
        }
        interfaceTitle = NetworkMonitor.displayNames()[name]
        localIP = NetworkMonitor.localIP(for: name)
    }

    // MARK: - Today and past days (persisted)

    var insights: UsageInsights {
        UsageInsights(history: usage, today: DayUsage(date: .now, down: todayDown, up: todayUp, hours: todayHours))
    }

    /// At midnight, or on the first launch of a new day: files the finished day and starts at zero.
    private func rollOverIfNeeded(now: Date = .now) {
        guard now >= nextMidnight else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        if let saved = defaults.object(forKey: "todayDate") as? Date {
            let daysDelta = calendar.daysAgo(saved, from: now)
            if daysDelta > 0 {
                usage.add(DayUsage(date: saved, down: todayDown, up: todayUp, hours: todayHours))
                todayDown = 0
                todayUp = 0
                todayHours = [UInt64](repeating: 0, count: 24)
                isDirty = true
            }
            // If daysDelta < 0 (clock/timezone moved backward across midnight), keep today's
            // counters rather than filing a future date that `prune` would immediately drop.
        }
        usage.prune(now: now)
        defaults.set(usage.data, forKey: "usageHistory")
        defaults.set(start, forKey: "todayDate")
        nextMidnight = calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
        saveToday(force: true)
    }

    /// The saved totals may be from an earlier day; `rollOverIfNeeded` then files them.
    private func loadToday() {
        usage = UsageHistory(data: defaults.data(forKey: "usageHistory"))
        todayDown = UInt64(defaults.string(forKey: "todayDown") ?? "") ?? 0
        todayUp = UInt64(defaults.string(forKey: "todayUp") ?? "") ?? 0
        if let data = defaults.data(forKey: "todayHours"),
           let hours = try? JSONDecoder().decode([UInt64].self, from: data), hours.count == 24 { todayHours = hours }
        rollOverIfNeeded()
    }

    func saveToday(force: Bool = false) {
        guard force || isDirty else { return }
        // Strings, because UserDefaults has no UInt64 type.
        defaults.set(String(todayDown), forKey: "todayDown")
        defaults.set(String(todayUp), forKey: "todayUp")
        defaults.set(try? encoder.encode(todayHours), forKey: "todayHours")
        lastSave = .now
        isDirty = false
    }
}
