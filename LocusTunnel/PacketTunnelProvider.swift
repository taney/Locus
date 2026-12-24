import Foundation
import NetworkExtension

/// Loopback packet tunnel: traffic to the peer address is rewritten and
/// written back on-device. `excludedRoutes = [.default()]` keeps every
/// other destination on the physical interface.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var plan = LoopbackTunnelSettings.routingPlan()!

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let providerConfiguration = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration

        let ifaceRaw = (options?[LoopbackTunnelSettings.ifaceConfigurationKey] as? String)
            ?? (providerConfiguration?[LoopbackTunnelSettings.ifaceConfigurationKey] as? String)
            ?? LoopbackTunnelSettings.defaultIfaceIP
        let peerRaw = (options?[LoopbackTunnelSettings.peerConfigurationKey] as? String)
            ?? (providerConfiguration?[LoopbackTunnelSettings.peerConfigurationKey] as? String)
            ?? LoopbackTunnelSettings.defaultPeerIP

        guard let resolved = LoopbackTunnelSettings.routingPlan(ifaceIP: ifaceRaw, peerIP: peerRaw) else {
            completionHandler(LoopbackTunnelError.invalidAddress)
            return
        }
        plan = resolved

        let ipv4 = NEIPv4Settings(addresses: [plan.iface.ip], subnetMasks: [plan.iface.subnetMask])
        ipv4.includedRoutes = [
            NEIPv4Route(destinationAddress: plan.includedPeerRoute.ip, subnetMask: plan.includedPeerRoute.subnetMask),
        ]
        ipv4.excludedRoutes = [.default()]

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: plan.tunnelRemoteAddress)
        settings.ipv4Settings = ipv4
        settings.mtu = NSNumber(value: plan.mtu)

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                completionHandler(error)
                return
            }
            self?.readPackets()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self else { return }
            var modified = packets
            for index in modified.indices {
                let family = protocols[index].int32Value
                LoopbackPacketRewriter.rewriteIPv4Packet(&modified[index], protocolFamily: family)
            }
            self.packetFlow.writePackets(modified, withProtocols: protocols)
            self.readPackets()
        }
    }
}

enum LoopbackTunnelError: LocalizedError {
    case invalidAddress

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "Loopback tunnel addresses are invalid."
        }
    }
}
