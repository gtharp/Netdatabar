import Darwin

/// Cumulative 64-bit byte counters for one interface.
struct ByteCounters: Sendable, Equatable {
    var received: UInt64
    var sent: UInt64
}

/// A network interface as the kernel reports it.
struct InterfaceInfo: Sendable, Hashable, Identifiable {
    let index: UInt32
    let name: String
    let flags: Int32
    var id: String { name }

    var isUp: Bool { flags & IFF_UP != 0 }
    var isLoopback: Bool { flags & IFF_LOOPBACK != 0 }

    /// Loopback, VPN/tunnel, AirDrop/AWDL, bridges and other virtual interfaces.
    /// Excluded from "Auto" unless the user picks one explicitly.
    var isVirtual: Bool {
        if isLoopback || flags & IFF_POINTOPOINT != 0 { return true }
        return Self.virtualPrefixes.contains { name.hasPrefix($0) }
    }

    static let virtualPrefixes = [
        "lo", "utun", "ipsec", "ppp", "tun", "tap", "gif", "stf", "wg",
        "awdl", "llw", "bridge", "anpi", "ap", "vmenet",
    ]
}

/// Reads per-interface counters with `sysctl(NET_RT_IFLIST2)`, which returns
/// `if_msghdr2` records carrying 64-bit `if_data64` counters. (`getifaddrs`
/// only exposes 32-bit `if_data` counters, which wrap at 4 GB.)
enum CounterReader {
    /// Counters for a single interface index. One small sysctl; called every tick.
    static func counters(index: UInt32) -> ByteCounters? {
        guard index != 0 else { return nil }
        var result: ByteCounters?
        walk(index: index) { msg in
            guard msg.ifm_index == index else { return true }
            result = ByteCounters(received: msg.ifm_data.ifi_ibytes, sent: msg.ifm_data.ifi_obytes)
            return false
        }
        return result
    }

    /// Every interface the kernel knows about. Used for the settings picker only.
    static func allInterfaces() -> [InterfaceInfo] {
        var list: [InterfaceInfo] = []
        walk(index: 0) { msg in
            var buf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            if if_indextoname(UInt32(msg.ifm_index), &buf) != nil {
                let name = String(decoding: buf.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
                list.append(InterfaceInfo(index: UInt32(msg.ifm_index), name: name, flags: msg.ifm_flags))
            }
            return true
        }
        return list
    }

    /// Walks the routing-socket records, calling `body` for each RTM_IFINFO2
    /// message until it returns false. `index` 0 means all interfaces.
    private static func walk(index: UInt32, _ body: (if_msghdr2) -> Bool) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else { return }

        buffer.withUnsafeBytes { raw in
            var offset = 0
            let headerSize = MemoryLayout<if_msghdr>.size
            while offset + headerSize <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let length = Int(header.ifm_msglen)
                guard length > 0 else { return }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= size {
                    let msg = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if !body(msg) { return }
                }
                offset += length
            }
        }
    }
}
