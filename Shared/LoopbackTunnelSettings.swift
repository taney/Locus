import Foundation

/// On-device loopback tunnel addressing, modeled after LocalDevVPN.
///
/// Defaults follow current `jkcoxson/LocalDevVPN` CIDR addressing
/// (`10.7.1.1/32` interface, `10.7.0.1/32` peer) plus the
/// `SiamSadik/LocalDevVPN` `/32` peer-route fix used on iOS 26.4+ / iOS 27
/// so lockdown subnet checks do not treat the peer as an on-link LAN host.
enum LoopbackTunnelSettings {
    static let defaultIfaceIP = "10.7.1.1"
    static let defaultIfacePrefix = 32
    static let defaultPeerIP = "10.7.0.1"
    static let defaultPeerPrefix = 32
    static let mtu = 1500

    static let ifaceConfigurationKey = "TunnelIfaceIP"
    static let peerConfigurationKey = "TunnelPeerIP"

    static let providerBundleIdentifier = "co.taney.locus.tunnel"
    static let localizedDescription = "Locus Loopback"
    static let serverAddress = "Locus Loopback"

    struct Endpoint: Equatable, Sendable {
        var ip: String
        var prefix: Int

        var subnetMask: String { LoopbackTunnelSettings.prefixToSubnetMask(prefix) }
        var cidr: String { "\(ip)/\(prefix)" }
    }

    struct RoutingPlan: Equatable, Sendable {
        var iface: Endpoint
        var peer: Endpoint
        var includedPeerRoute: Endpoint
        var excludesDefaultRoute: Bool
        var tunnelRemoteAddress: String
        var mtu: Int
    }

    static func parseEndpoint(_ raw: String, defaultPrefix: Int) -> Endpoint? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        let ip = String(parts[0]).trimmingCharacters(in: .whitespaces)
        guard isIPv4(ip) else { return nil }
        let prefix: Int
        if parts.count == 2, let parsed = Int(parts[1].trimmingCharacters(in: .whitespaces)), (0...32).contains(parsed) {
            prefix = parsed
        } else if parts.count == 1 {
            prefix = defaultPrefix
        } else {
            return nil
        }
        return Endpoint(ip: ip, prefix: prefix)
    }

    static func routingPlan(
        ifaceIP: String = defaultIfaceIP,
        peerIP: String = defaultPeerIP
    ) -> RoutingPlan? {
        guard let iface = parseEndpoint(ifaceIP, defaultPrefix: defaultIfacePrefix),
              let peer = parseEndpoint(peerIP, defaultPrefix: defaultPeerPrefix) else {
            return nil
        }
        // Always pin the peer as a /32 host route so a wider interface mask
        // cannot claim the surrounding LAN (iOS 26.4+ / 27 lockdown checks).
        let peerRoute = Endpoint(ip: peer.ip, prefix: 32)
        let ifaceHost = Endpoint(ip: iface.ip, prefix: 32)
        return RoutingPlan(
            iface: ifaceHost,
            peer: peerRoute,
            includedPeerRoute: peerRoute,
            excludesDefaultRoute: true,
            tunnelRemoteAddress: peerRoute.ip,
            mtu: mtu
        )
    }

    static func prefixToSubnetMask(_ prefix: Int) -> String {
        let clamped = min(32, max(0, prefix))
        let mask: UInt32 = clamped == 0 ? 0 : ~((1 << (32 - clamped)) - 1)
        let b1 = (mask >> 24) & 0xFF
        let b2 = (mask >> 16) & 0xFF
        let b3 = (mask >> 8) & 0xFF
        let b4 = mask & 0xFF
        return "\(b1).\(b2).\(b3).\(b4)"
    }

    static func isIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let n = Int(part), (0...255).contains(n) else {
                return false
            }
            if part.count > 1, part.first == "0" { return false }
            return true
        }
    }

    static func providerConfiguration(
        ifaceIP: String = defaultIfaceIP,
        peerIP: String = defaultPeerIP
    ) -> [String: String] {
        [
            ifaceConfigurationKey: ifaceIP,
            peerConfigurationKey: peerIP,
        ]
    }
}
