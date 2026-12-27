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

    func testTimedOutDaemonRetryAfterBlinkStillRestoresCellular() {
        // Mirrors handleStage("blinked"): retryDaemon returned false.
        let initial = NetworkSnapshot(
            hadWiFi: false,
            hadCellular: true,
            vpnKind: .none,
            utunAddress: nil,
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        let session = BootstrapSession(
            id: UUID(),
            startedAt: Date(),
            phase: .failed,
            initialSnapshot: initial
        )
        let action = ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false)
        XCTAssertNotEqual(action, .none)
        XCTAssertEqual(action, .restoreCellular)
    }

    func testWireGuardNoLoopbackTimeoutRestoresCellularOrVPN() {
        var snapshot = NetworkSnapshot(
            hadWiFi: false,
            hadCellular: false,
            vpnKind: .vpnNoLoopback,
            utunAddress: "10.8.0.2",
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        var session = BootstrapSession(id: UUID(), startedAt: Date(), phase: .failed, initialSnapshot: snapshot)
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreCellular
        )
        snapshot.shouldRestorePreviousVPN = true
        session.initialSnapshot = snapshot
        session.launchedLocalDevVPN = false
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreCellular
        )
        session.launchedLocalDevVPN = true
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreVPN
        )
    }
}
