import XCTest
@testable import Locus

final class LoopbackTunnelSettingsTests: XCTestCase {
    func testDefaultPeerIsSlash32Loopback() {
        let plan = LoopbackTunnelSettings.routingPlan()
        XCTAssertNotNil(plan)
        XCTAssertEqual(plan?.peer.ip, "10.7.0.1")
        XCTAssertEqual(plan?.peer.prefix, 32)
        XCTAssertEqual(plan?.includedPeerRoute.ip, "10.7.0.1")
        XCTAssertEqual(plan?.includedPeerRoute.subnetMask, "255.255.255.255")
        XCTAssertEqual(plan?.iface.ip, "10.7.1.1")
        XCTAssertEqual(plan?.iface.prefix, 32)
        XCTAssertEqual(plan?.iface.subnetMask, "255.255.255.255")
        XCTAssertEqual(plan?.excludesDefaultRoute, true)
        XCTAssertEqual(plan?.tunnelRemoteAddress, "10.7.0.1")
    }

    func testCIDRPeerInputKeepsHostRoute() {
        let plan = LoopbackTunnelSettings.routingPlan(ifaceIP: "10.7.1.1/32", peerIP: "10.7.0.1/32")
        XCTAssertEqual(plan?.peer.cidr, "10.7.0.1/32")
        XCTAssertEqual(plan?.includedPeerRoute.prefix, 32)
    }

    func testWiderPeerPrefixStillInstallsSlash32Route() {
        let plan = LoopbackTunnelSettings.routingPlan(peerIP: "10.7.0.1/24")
        XCTAssertEqual(plan?.includedPeerRoute.prefix, 32)
        XCTAssertEqual(plan?.includedPeerRoute.subnetMask, "255.255.255.255")
    }

    func testInvalidAddressRejected() {
        XCTAssertNil(LoopbackTunnelSettings.routingPlan(peerIP: "not-an-ip"))
        XCTAssertNil(LoopbackTunnelSettings.parseEndpoint("10.7.0", defaultPrefix: 32))
        XCTAssertFalse(LoopbackTunnelSettings.isIPv4("10.7.0.256"))
    }

    func testProviderConfigurationKeys() {
        let config = LoopbackTunnelSettings.providerConfiguration()
        XCTAssertEqual(config[LoopbackTunnelSettings.ifaceConfigurationKey], "10.7.1.1")
        XCTAssertEqual(config[LoopbackTunnelSettings.peerConfigurationKey], "10.7.0.1")
        XCTAssertEqual(LoopbackTunnelSettings.providerBundleIdentifier, "co.taney.locus.tunnel")
    }

    func testIPv4PacketSwapRewritesAddressesOnly() {
        var packet = Data(count: 20)
        // src 10.7.1.1, dst 10.7.0.1
        packet[12] = 10; packet[13] = 7; packet[14] = 1; packet[15] = 1
        packet[16] = 10; packet[17] = 7; packet[18] = 0; packet[19] = 1

        XCTAssertTrue(LoopbackPacketRewriter.rewriteIPv4Packet(&packet))
        XCTAssertEqual(Array(packet[12..<16]), [10, 7, 0, 1])
        XCTAssertEqual(Array(packet[16..<20]), [10, 7, 1, 1])
    }

    func testNonIPv4PacketUnchanged() {
        var packet = Data([0x60, 0x00, 0x00, 0x00])
        let original = packet
        XCTAssertFalse(LoopbackPacketRewriter.rewriteIPv4Packet(&packet, protocolFamily: 30))
        XCTAssertEqual(packet, original)
    }
}
