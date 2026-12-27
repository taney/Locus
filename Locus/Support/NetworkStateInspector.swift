import Darwin
import Foundation
import Network

enum VPNKind: String, Codable, Equatable, Sendable {
    case localLoopback
    case remoteLoopback
    case vpnNoLoopback
    case none
}

struct InterfaceRecord: Equatable, Sendable {
    var name: String
    var address: String
    var family: Int32
}

struct NetworkSnapshot: Codable, Equatable, Sendable {
    var hadWiFi: Bool
    var hadCellular: Bool
    var vpnKind: VPNKind
    var utunAddress: String?
    var shouldRestorePreviousVPN: Bool
    var loopbackReachable: Bool

    var badge: String {
        let radio: String
        if hadWiFi {
            radio = "Wi-Fi"
        } else if hadCellular {
            radio = "Cellular"
        } else {
            radio = "Offline"
        }
        switch vpnKind {
        case .localLoopback:
            return "\(radio) • Loopback"
        case .remoteLoopback:
            return "\(radio) • OpenWrt VPN"
        case .vpnNoLoopback:
            return "\(radio) • VPN"
        case .none:
            return "\(radio) • No Loopback"
        }
    }
}

/// Classifies Wi-Fi, Cellular, and VPN/loopback from interface records.
/// Live reads use `getifaddrs()`, `NWPathMonitor`, and the lockdown probe.
enum NetworkStateInspector {
    static let restorePreviousVPNKey = "locus.restorePreviousVPN"

    static func restorePreviousVPNEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: restorePreviousVPNKey)
    }

    static func setRestorePreviousVPN(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: restorePreviousVPNKey)
    }

    static func classify(
        interfaces: [InterfaceRecord],
        loopbackReachable: Bool,
        restorePreviousVPN: Bool,
        pathWiFi: Bool = false,
        pathCellular: Bool = false
    ) -> NetworkSnapshot {
        let wifi = pathWiFi || interfaces.contains { record in
            record.name == "en0" && isIPAddress(record.address)
        }
        let cellular = pathCellular || interfaces.contains { record in
            record.name.hasPrefix("pdp_ip") && isIPAddress(record.address)
        }

        let utuns = interfaces.filter { $0.name.hasPrefix("utun") && $0.family == AF_INET && isIPv4($0.address) }
        let localUtun = utuns.first { $0.address.hasPrefix("10.7.") }
        let remoteUtun = utuns.first { !$0.address.hasPrefix("10.7.") }

        let kind: VPNKind
        let utunAddress: String?
        if localUtun != nil, loopbackReachable {
            kind = .localLoopback
            utunAddress = localUtun?.address
        } else if remoteUtun != nil, loopbackReachable {
            // OpenWrt / remote WireGuard is only “loopback” when the path probe
            // actually reached the phone (connect or RST). Restore Previous VPN
            // must not invent that classification.
            kind = .remoteLoopback
            utunAddress = remoteUtun?.address
        } else if remoteUtun != nil {
            kind = .vpnNoLoopback
            utunAddress = remoteUtun?.address
        } else if loopbackReachable, localUtun != nil {
            kind = .localLoopback
            utunAddress = localUtun?.address
        } else if loopbackReachable, remoteUtun != nil {
            kind = .remoteLoopback
            utunAddress = remoteUtun?.address
        } else {
            // A probe with no live utun is not OpenWrt. After Control Center
            // turns the VPN off, leftover path-ready must not keep the badge.
            kind = .none
            utunAddress = localUtun?.address ?? remoteUtun?.address
        }

        let shouldRestore = kind == .remoteLoopback
            || (kind == .vpnNoLoopback && restorePreviousVPN)

        return NetworkSnapshot(
            hadWiFi: wifi,
            hadCellular: cellular,
            vpnKind: kind,
            utunAddress: utunAddress,
            shouldRestorePreviousVPN: shouldRestore,
            loopbackReachable: loopbackReachable
        )
    }

    static func liveInterfaces() -> [InterfaceRecord] {
        var records: [InterfaceRecord] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            if let address = interface.ifa_addr, let namePtr = interface.ifa_name {
                let family = Int32(address.pointee.sa_family)
                if family == AF_INET || family == AF_INET6 {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let length = family == AF_INET
                        ? socklen_t(MemoryLayout<sockaddr_in>.size)
                        : socklen_t(MemoryLayout<sockaddr_in6>.size)
                    if getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        records.append(
                            InterfaceRecord(
                                name: String(cString: namePtr),
                                address: String(cString: host),
                                family: family
                            )
                        )
                    }
                }
            }
            pointer = interface.ifa_next
        }
        return records
    }

    static func snapshot(
        loopbackReachable: Bool,
        path: NetworkPathKind,
        restorePreviousVPN: Bool = restorePreviousVPNEnabled()
    ) -> NetworkSnapshot {
        classify(
            interfaces: liveInterfaces(),
            loopbackReachable: loopbackReachable,
            restorePreviousVPN: restorePreviousVPN,
            pathWiFi: path == .wifi,
            pathCellular: path == .cellular
        )
    }

    static func isIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
    }

    static func isIPAddress(_ value: String) -> Bool {
        if isIPv4(value) { return true }
        return value.contains(":") && !value.hasPrefix("fe80:")
    }
}
