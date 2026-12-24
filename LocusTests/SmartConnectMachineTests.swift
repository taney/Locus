import XCTest
@testable import Locus

final class SmartConnectMachineTests: XCTestCase {
    func testLoopbackAlreadyPresentSkipsVPNAndShortcut() {
        XCTAssertEqual(
            SmartConnectMachine.decide(loopbackReachable: true, path: .wifi),
            .alreadyReady
        )
        XCTAssertEqual(
            SmartConnectMachine.decide(loopbackReachable: true, path: .cellular),
            .alreadyReady
        )
    }

    func testWiFiWithoutLoopbackStartsVPNOnly() {
        XCTAssertEqual(
            SmartConnectMachine.decide(loopbackReachable: false, path: .wifi),
            .startVPNOnly
        )
    }

    func testCellularWithoutLoopbackTriggersShortcut() {
        XCTAssertEqual(
            SmartConnectMachine.decide(loopbackReachable: false, path: .cellular),
            .runCellularShortcut
        )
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
