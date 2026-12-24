import Darwin
import Network
import Observation
import SystemConfiguration

/// Tracks the primary physical interface with NWPathMonitor.
@MainActor @Observable
final class NetworkMonitor {
    /// BSD name of the primary physical interface (e.g. "en0"), or nil when offline.
    private(set) var primaryName: String?
    private(set) var isConnected = false
    /// Bumped on every path change so dependents can refresh (local IP, etc.).
    private(set) var generation = 0

    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            for await path in NWPathMonitor() {
                guard let self else { return }
                // availableInterfaces is in preference order; skip loopback and
                // `.other` (utun/ipsec VPN tunnels) to land on the physical link.
                let physical = path.availableInterfaces.first {
                    [.wifi, .wiredEthernet, .cellular].contains($0.type)
                }
                self.primaryName = physical?.name
                self.isConnected = path.status == .satisfied
                self.generation &+= 1
            }
        }
    }

    // MARK: - Interface details (called on demand, not per tick)

    /// First IPv4 address of `name`, else a non-link-local IPv6 address.
    nonisolated static func localIP(for name: String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }
        var v6: String?
        var ptr = head
        while let ifa = ptr {
            defer { ptr = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, String(cString: ifa.pointee.ifa_name) == name else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
            if family == AF_INET { return ip }
            if v6 == nil, !ip.hasPrefix("fe80") { v6 = ip }
        }
        return v6
    }

    /// Friendly names from SystemConfiguration, e.g. ["en0": "Wi-Fi"].
    nonisolated static func displayNames() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var names: [String: String] = [:]
        for iface in all {
            if let bsd = SCNetworkInterfaceGetBSDName(iface) as String?,
               let display = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String? {
                names[bsd] = display
            }
        }
        return names
    }
}
