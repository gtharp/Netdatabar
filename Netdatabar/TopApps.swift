import Darwin
import Foundation
import Observation
import os
import SwiftUI

/// Current traffic of one app or service, with its helper processes added in.
struct AppTraffic: Identifiable, Sendable, Equatable {
    let name: String
    var down: Double
    var up: Double
    var id: String { name }
    var total: Double { down + up }
}

/// The apps and services using the network most right now, from macOS's own `nettop`.
/// Owned by the live view: `nettop` runs only while that view is on screen.
@MainActor @Observable
final class TopApps {
    enum State { case measuring, running, unavailable }

    nonisolated static let limit = 5

    private(set) var state = State.measuring
    private(set) var apps: [AppTraffic] = []

    /// Runs until the calling task is cancelled, which also ends `nettop`.
    func run() async {
        state = .measuring
        apps = []
        for await top in NettopReader.topApps(limit: Self.limit) {
            apps = top
            state = .running
        }
        if !Task.isCancelled {
            apps = []
            state = .unavailable
        }
    }
}

// MARK: - nettop

struct ProcessBytes: Sendable, Equatable {
    let name: String
    let pid: pid_t
    let down: UInt64
    let up: UInt64
}

enum NettopReader {
    /// Active `nettop` processes, tracked so `terminateAll()` can clean up synchronously on quit.
    private static let activeProcesses = OSAllocatedUnfairLock(initialState: [ObjectIdentifier: Process]())

    static var activeProcessCount: Int {
        activeProcesses.withLock(\.count)
    }

    /// Terminates and reaps all running `nettop` children immediately (called on app quit).
    static func terminateAll() {
        let processes = activeProcesses.withLock { state -> [Process] in
            let list = Array(state.values)
            state.removeAll()
            return list
        }
        for process in processes {
            stopAndReap(process)
        }
    }

    /// Aggregated top apps every two seconds. Parsing and executable-path resolution
    /// run off the main actor so `@MainActor` only receives the final top-N array.
    static func topApps(limit: Int = TopApps.limit) -> AsyncStream<[AppTraffic]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            var master: Int32 = -1
            var slave: Int32 = -1
            // Give nettop a direct PTY so stdout is line-buffered without `/usr/bin/script`.
            // Owning `nettop` directly ensures SIGTERM terminates it instead of orphaning it.
            guard openpty(&master, &slave, nil, nil, nil) == 0 else {
                continuation.finish()
                return
            }
            let masterFD = master
            _ = fcntl(masterFD, F_SETFD, FD_CLOEXEC)
            _ = fcntl(slave, F_SETFD, FD_CLOEXEC)

            let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
            let nettop = Process()
            nettop.executableURL = URL(filePath: "/usr/bin/nettop")
            // Per process, deltas, endless CSV, raw numbers, no name lookups, no loopback.
            nettop.arguments = ["-P", "-d", "-L", "0", "-s", "2",
                                "-x", "-n", "-t", "external", "-J", "bytes_in,bytes_out"]
            nettop.standardInput = slaveHandle
            nettop.standardOutput = slaveHandle
            nettop.standardError = FileHandle.nullDevice

            do {
                try nettop.run()
            } catch {
                try? slaveHandle.close()
                Darwin.close(masterFD)
                continuation.finish()
                return
            }
            // Close the parent's copy of the slave PTY so `masterFD` hits EOF/EIO when `nettop` exits.
            try? slaveHandle.close()

            let key = ObjectIdentifier(nettop)
            activeProcesses.withLock { $0[key] = nettop }

            continuation.onTermination = { _ in
                activeProcesses.withLock { _ = $0.removeValue(forKey: key) }
                if nettop.isRunning { nettop.terminate() }
            }

            Thread.detachNewThread {
                defer {
                    Darwin.close(masterFD)
                    activeProcesses.withLock { _ = $0.removeValue(forKey: key) }
                    stopAndReap(nettop)
                    continuation.finish()
                }
                var nameCache: [String: String] = [:]
                read(from: masterFD) { processes, seconds in
                    // Keep cache bounded if the popover stays open for a long time.
                    if nameCache.count > 512 { nameCache.removeAll(keepingCapacity: true) }
                    let top = aggregate(processes, seconds: seconds, limit: limit, cache: &nameCache)
                    continuation.yield(top)
                }
            }
        }
    }

    private static func stopAndReap(_ process: Process) {
        if process.isRunning {
            process.terminate()
            let deadline = ContinuousClock.now + .milliseconds(250)
            while process.isRunning, ContinuousClock.now < deadline {
                usleep(10_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
    }

    /// Aggregates per-process deltas into sorted top apps, resolving bundle names via `cache`.
    static func aggregate(_ processes: [ProcessBytes], seconds: Double, limit: Int,
                          cache: inout [String: String]) -> [AppTraffic] {
        var traffic: [String: AppTraffic] = [:]
        for process in processes where process.down + process.up > 0 {
            let key = "\(process.name).\(process.pid)"
            let name = cache[key] ?? ProcessName.resolve(pid: process.pid, fallback: process.name)
            cache[key] = name
            traffic[name, default: AppTraffic(name: name, down: 0, up: 0)].down
                += Double(process.down) / seconds
            traffic[name]?.up += Double(process.up) / seconds
        }
        return Array(traffic.values
            .sorted { ($0.total, $1.name) > ($1.total, $0.name) }
            .prefix(limit))
    }

    /// Reads newline-framed output from `nettop` until it exits.
    ///
    /// Each sample begins with `,bytes_in,bytes_out,`. Complete lines are buffered and
    /// flushed either when the next header arrives or after a brief silence on a clean
    /// line boundary (so a momentary CPU stall never slices a line or spikes the rate).
    private static func read(from descriptor: Int32, emit: ([ProcessBytes], Double) -> Void) {
        var lineBytes: [UInt8] = []
        var sampleLines: [String] = []
        var sawHeader = false
        var previous: ContinuousClock.Instant?
        var chunk = [UInt8](repeating: 0, count: 16_384)

        func flushSample() {
            guard !sampleLines.isEmpty else { return }
            let now = ContinuousClock.now
            // The first sample holds totals since each process started, not a delta rate.
            if let prev = previous {
                let seconds = max(0.5, (now - prev) / .seconds(1))
                emit(parse(lines: sampleLines), seconds)
            }
            previous = now
            sampleLines.removeAll(keepingCapacity: true)
        }

        while true {
            let waitForSilence = !sampleLines.isEmpty && lineBytes.isEmpty
            var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&event, 1, waitForSilence ? 150 : -1)
            if ready < 0 {
                if errno == EINTR { continue }
                return
            }
            if ready == 0 {
                flushSample()
                continue
            }
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            guard count > 0 else { return }

            for byte in chunk[..<count] {
                if byte == 0x0A { // '\n'
                    if lineBytes.last == 0x0D { lineBytes.removeLast() } // strip '\r'
                    let line = String(decoding: lineBytes, as: UTF8.self)
                    lineBytes.removeAll(keepingCapacity: true)
                    if isHeaderLine(line) {
                        if sawHeader { flushSample() }
                        sawHeader = true
                    } else if sawHeader, !line.isEmpty {
                        sampleLines.append(line)
                    }
                } else {
                    lineBytes.append(byte)
                }
            }
        }
    }

    static func isHeaderLine(_ line: String) -> Bool {
        line.contains(",bytes_in,bytes_out")
    }

    /// Lines look like "Google Chrome H.812,5120,300,". The header has no numbers, so it drops out.
    static func parse(_ text: String) -> [ProcessBytes] {
        parse(lines: text.split(whereSeparator: \.isNewline).map(String.init))
    }

    static func parse(lines: [String]) -> [ProcessBytes] {
        lines.compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 4,
                  let down = UInt64(fields[fields.count - 3]),
                  let up = UInt64(fields[fields.count - 2]) else { return nil }
            let process = fields.dropLast(3).joined(separator: ",")
            guard let dot = process.lastIndex(of: "."),
                  let pid = pid_t(process[process.index(after: dot)...]) else { return nil }
            return ProcessBytes(name: String(process[..<dot]), pid: pid, down: down, up: up)
        }
    }
}

/// nettop cuts names short and lists helpers separately; the executable's path tells more.
enum ProcessName {
    static func resolve(pid: pid_t, fallback: String) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return fallback }
        return name(path: String(decoding: buffer[..<Int(length)], as: UTF8.self)) ?? fallback
    }

    /// The outermost app's name, so helpers count toward their app; otherwise the executable's.
    static func name(path: String) -> String? {
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        // VPNs often run as system extensions, whose executables have names like bundle IDs.
        if let end = path.range(of: ".systemextension/"),
           let info = Bundle(path: String(path[..<end.upperBound]))?.infoDictionary,
           let title = info["CFBundleDisplayName"] as? String { return title }
        // Some tools name the executable after its version: ".../claude/versions/2.1.0".
        return parts.last { $0 != "versions" && $0.contains(where: \.isLetter) }.map(String.init)
    }
}

// MARK: - Standard theme

struct TopAppsView: View {
    let unit: RateUnit
    @State private var top = TopApps()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Top apps")
                Spacer()
                Image(systemName: "arrow.down").foregroundStyle(Theme.standard.down)
                    .frame(width: 68, alignment: .trailing)
                    .accessibilityLabel("Download")
                Image(systemName: "arrow.up").foregroundStyle(Theme.standard.up)
                    .frame(width: 68, alignment: .trailing)
                    .accessibilityLabel("Upload")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            // Always the same number of rows, so the popover keeps its height.
            ForEach(0..<TopApps.limit, id: \.self) { index in
                if index < top.apps.count {
                    let app = top.apps[index]
                    HStack {
                        Text(app.name).truncationMode(.middle).help(app.name)
                        Spacer(minLength: 0)
                        Text(Format.rate(app.down, unit: unit)).frame(width: 68, alignment: .trailing)
                        Text(Format.rate(app.up, unit: unit)).frame(width: 68, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text(index == 0 ? top.placeholder : " ").foregroundStyle(.secondary)
                }
            }
            .font(.callout.monospacedDigit())
            .lineLimit(1)
        }
        .task { await top.run() }
    }
}

extension TopApps {
    /// Shown in place of the first row while there are no apps to list.
    var placeholder: String {
        switch state {
        case .measuring: "Measuring…"
        case .running: "No traffic right now"
        case .unavailable: "Not available"
        }
    }
}
