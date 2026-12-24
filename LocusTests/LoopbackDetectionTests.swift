import XCTest
import Network
@testable import Locus

final class LoopbackDetectionTests: XCTestCase {
    func testOpenWrtWireGuardRouteIsNotLocalLoopback() {
        XCTAssertFalse(
            LocalDevVPN.isLocalLoopback(
                routeSource: "10.8.0.2",
                routeInterface: "utun3",
                tunnelAddresses: ["10.8.0.2"],
                target: "10.7.0.1"
            )
        )
        XCTAssertFalse(LocalDevVPN.isLocalLoopbackAddress("10.8.0.2"))
        XCTAssertTrue(LocalDevVPN.isTunnelInterface("utun3"))
    }

    func testLocalDevVPNSlash32SourceIsLocalLoopback() {
        XCTAssertTrue(
            LocalDevVPN.isLocalLoopback(
                routeSource: "10.7.1.1",
                routeInterface: "utun4",
                tunnelAddresses: ["10.7.1.1"],
                target: "10.7.0.1"
            )
        )
    }

    func testLegacyLocalLoopbackAddressOnUtun() {
        XCTAssertTrue(
            LocalDevVPN.isLocalLoopback(
                routeSource: nil,
                routeInterface: nil,
                tunnelAddresses: ["10.7.0.2"],
                target: "10.7.0.1"
            )
        )
    }

    func testProbeOutcomeSeparatesPathFromDaemon() {
        XCTAssertTrue(LoopbackProbeOutcome.daemonReady.daemonReady)
        XCTAssertTrue(LoopbackProbeOutcome.daemonReady.pathReady)
        XCTAssertFalse(LoopbackProbeOutcome.pathOnly.daemonReady)
        XCTAssertTrue(LoopbackProbeOutcome.pathOnly.pathReady)
        XCTAssertFalse(LoopbackProbeOutcome.unreachable.pathReady)
    }

    func testResetMeansDaemonAsleepNotReady() {
        XCTAssertTrue(LoopbackProbe.isDaemonAsleep(.posix(.ECONNRESET)))
        XCTAssertTrue(LoopbackProbe.isDaemonAsleep(.posix(.ECONNREFUSED)))
        XCTAssertFalse(LoopbackProbe.isDaemonAsleep(.posix(.ETIMEDOUT)))
    }

    func testTunnelCreateErrorMentionsCellularDaemon() {
        LocationEngine.lastFailureDetail = "Connection reset by peer"
        let message = LocationEngineError.tunnelCreate.errorDescription ?? ""
        XCTAssertTrue(message.contains("remotepairingd"))
        XCTAssertTrue(message.contains("Connection reset by peer"))
        LocationEngine.lastFailureDetail = nil
    }
}
