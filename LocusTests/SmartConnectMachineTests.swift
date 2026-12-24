import XCTest
@testable import Locus

final class SmartConnectMachineTests: XCTestCase {
    func testDaemonReadySkipsVPNAndShortcut() {
        XCTAssertEqual(
            SmartConnectMachine.decide(daemonReady: true, path: .wifi),
            .alreadyReady
        )
        XCTAssertEqual(
            SmartConnectMachine.decide(daemonReady: true, path: .cellular),
            .alreadyReady
        )
    }

    func testWiFiWithoutDaemonStartsVPNOnly() {
        XCTAssertEqual(
            SmartConnectMachine.decide(daemonReady: false, path: .wifi),
            .startVPNOnly
        )
    }

    func testCellularWithoutDaemonTriggersShortcutEvenIfPathLooksUp() {
        XCTAssertEqual(
            SmartConnectMachine.decide(daemonReady: false, path: .cellular),
            .runCellularShortcut
        )
    }

    func testProbeTargetsRemotePairingPort() {
        XCTAssertEqual(SmartConnectMachine.probePort, 49152)
    }

    func testStatusLabels() {
        XCTAssertEqual(SmartConnectMachine.statusLabel(loopbackReady: true, path: .cellular), "Loopback Ready")
        XCTAssertEqual(SmartConnectMachine.statusLabel(loopbackReady: false, path: .wifi), "Wi-Fi")
        XCTAssertEqual(SmartConnectMachine.statusLabel(loopbackReady: false, path: .cellular), "Cellular")
    }

    func testAutoConnectDefaultsOnWhenPaired() {
        let defaults = UserDefaults(suiteName: "locus.tests.autoconnect")!
        defaults.removePersistentDomain(forName: "locus.tests.autoconnect")
        XCTAssertTrue(SmartConnectMachine.autoConnectEnabled(hasPairingFile: true, defaults: defaults))
        XCTAssertFalse(SmartConnectMachine.autoConnectEnabled(hasPairingFile: false, defaults: defaults))
        SmartConnectMachine.setAutoConnectEnabled(false, defaults: defaults)
        XCTAssertFalse(SmartConnectMachine.autoConnectEnabled(hasPairingFile: true, defaults: defaults))
    }

    func testConnectURLDoesNotRetriggerWhileHandshaking() {
        var machine = CellularConnectMachine()
        machine.begin(startBuiltInVPN: false, hasPendingTeleport: false)
        XCTAssertTrue(machine.handleConnectURL(URL(string: "locus://connect")!))
        XCTAssertEqual(machine.phase, .handshaking)
        XCTAssertTrue(machine.handleConnectURL(URL(string: "locus://connect")!))
        XCTAssertEqual(machine.phase, .handshaking)
        XCTAssertFalse(machine.handleReturnToApp())
    }
}
