import XCTest
@testable import Locus

final class ConnectionJournalTests: XCTestCase {
    func testLocalLoopbackClassification() {
        let snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "en0", address: "192.168.1.20", family: AF_INET),
                InterfaceRecord(name: "utun4", address: "10.7.1.1", family: AF_INET),
            ],
            loopbackReachable: true,
            restorePreviousVPN: false
        )
        XCTAssertEqual(snapshot.vpnKind, .localLoopback)
        XCTAssertTrue(snapshot.hadWiFi)
        XCTAssertEqual(snapshot.badge, "Wi-Fi • Loopback")
    }

    func testRemoteLoopbackClassification() {
        let snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
                InterfaceRecord(name: "utun3", address: "10.8.0.2", family: AF_INET),
            ],
            loopbackReachable: true,
            restorePreviousVPN: false
        )
        XCTAssertEqual(snapshot.vpnKind, .remoteLoopback)
        XCTAssertTrue(snapshot.hadCellular)
        XCTAssertEqual(snapshot.badge, "Cellular • OpenWrt VPN")
    }

    func testNoneClassification() {
        let snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
            ],
            loopbackReachable: false,
            restorePreviousVPN: false
        )
        XCTAssertEqual(snapshot.vpnKind, .none)
        XCTAssertEqual(snapshot.badge, "Cellular • No Loopback")
    }

    func testRestorePreviousVPNDoesNotInventOpenWrtLoopback() {
        let snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
                InterfaceRecord(name: "utun3", address: "10.8.0.2", family: AF_INET),
            ],
            loopbackReachable: false,
            restorePreviousVPN: true
        )
        XCTAssertEqual(snapshot.vpnKind, .vpnNoLoopback)
        XCTAssertEqual(snapshot.badge, "Cellular • VPN")
        XCTAssertTrue(snapshot.shouldRestorePreviousVPN)
        XCTAssertEqual(ConnectionJournal.restoreAction(for: snapshot), .restoreCellular)
        XCTAssertTrue(ConnectionJournal.remoteVPNWasUp(snapshot))
    }

    func testRemoteLoopbackRestoresVPN() {
        let snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "utun2", address: "10.8.0.2", family: AF_INET),
            ],
            loopbackReachable: true,
            restorePreviousVPN: true
        )
        XCTAssertEqual(
            ConnectionJournal.restoreAction(for: snapshot, afterCellularBlink: true),
            .restoreCellular
        )
        XCTAssertTrue(ConnectionJournal.shouldRestorePreviousVPN(snapshot))
        XCTAssertTrue(ConnectionJournal.remoteVPNWasUp(snapshot))
    }

    func testNoInitialLoopbackRestoresCellularOnly() {
        var snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
            ],
            loopbackReachable: false,
            restorePreviousVPN: false
        )
        snapshot.hadCellular = true
        XCTAssertEqual(snapshot.vpnKind, .none)
        XCTAssertEqual(ConnectionJournal.restoreAction(for: snapshot), .restoreCellular)
        XCTAssertFalse(ConnectionJournal.shouldRestorePreviousVPN(snapshot))
    }

    func testAutoHealAfterKillWhenCellularLeftOff() {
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
            startedAt: Date().addingTimeInterval(-5),
            phase: .awaitingBlink,
            initialSnapshot: initial
        )
        let live = NetworkSnapshot(
            hadWiFi: false,
            hadCellular: false,
            vpnKind: .none,
            utunAddress: nil,
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        XCTAssertTrue(ConnectionJournal.shouldAutoHeal(session: session, live: live, afterKill: true))
        XCTAssertFalse(ConnectionJournal.shouldAutoHeal(session: session, live: live, afterKill: false))
    }

    func testStaleSessionClearsWhenNetworkHealthy() {
        let initial = NetworkSnapshot(
            hadWiFi: true,
            hadCellular: false,
            vpnKind: .none,
            utunAddress: nil,
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        let session = BootstrapSession(
            id: UUID(),
            startedAt: Date().addingTimeInterval(-120),
            phase: .awaitingBlink,
            initialSnapshot: initial
        )
        let live = NetworkSnapshot(
            hadWiFi: true,
            hadCellular: false,
            vpnKind: .localLoopback,
            utunAddress: "10.7.1.1",
            shouldRestorePreviousVPN: false,
            loopbackReachable: true
        )
        XCTAssertTrue(ConnectionJournal.shouldClearStale(session: session, live: live))
    }

    func testBlinkDaemonRestoreDoneTransitions() {
        var phase = BootstrapPhase.idle
        phase = BootstrapStageMachine.reduce(phase: phase, event: .startBlink)
        XCTAssertEqual(phase, .awaitingBlink)
        phase = BootstrapStageMachine.reduce(phase: phase, event: .stageBlinked)
        XCTAssertEqual(phase, .connectingDaemon)
        phase = BootstrapStageMachine.reduce(phase: phase, event: .daemonConnected)
        XCTAssertEqual(phase, .awaitingRestore)
        phase = BootstrapStageMachine.reduce(phase: phase, event: .stageDone)
        XCTAssertEqual(phase, .idle)
    }

    func testShortcutInputURLAndStageParsing() {
        let url = CellularConnectMachine.shortcutRunURL(name: "Locus Cellular Connect", input: "restore_vpn")
        let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first(where: { $0.name == "text" })?.value, "restore_vpn")
        XCTAssertEqual(
            CellularConnectMachine.connectStage(from: URL(string: "locus://connect?stage=blinked")!),
            "blinked"
        )
        XCTAssertEqual(
            CellularConnectMachine.connectStage(from: URL(string: "locus://connect?stage=done")!),
            "done"
        )
    }

    func testFailedBlinkStillRestoresCellularWhenHadCellularWasStale() {
        let snapshot = NetworkSnapshot(
            hadWiFi: false,
            hadCellular: false,
            vpnKind: .vpnNoLoopback,
            utunAddress: "10.8.0.2",
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        let session = BootstrapSession(
            id: UUID(),
            startedAt: Date(),
            phase: .failed,
            initialSnapshot: snapshot
        )
        XCTAssertEqual(ConnectionJournal.restoreAction(for: snapshot), .none)
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: true),
            .restoreCellular
        )
    }

    func testBlinkOnWiFiWithCellularAlreadyOffDoesNotForceCellularRestore() {
        let snapshot = NetworkSnapshot(
            hadWiFi: true,
            hadCellular: false,
            vpnKind: .none,
            utunAddress: nil,
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        XCTAssertEqual(
            ConnectionJournal.restoreAction(for: snapshot, afterCellularBlink: true),
            .none
        )
    }

    func testWireGuardWithoutLoopbackRestoresVPNOnlyWhenSettingEnabled() {
        let off = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
                InterfaceRecord(name: "utun3", address: "10.8.0.2", family: AF_INET),
            ],
            loopbackReachable: false,
            restorePreviousVPN: false
        )
        XCTAssertEqual(off.vpnKind, .vpnNoLoopback)
        XCTAssertEqual(ConnectionJournal.restoreAction(for: off, afterCellularBlink: true), .restoreCellular)

        let on = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
                InterfaceRecord(name: "utun3", address: "10.8.0.2", family: AF_INET),
            ],
            loopbackReachable: false,
            restorePreviousVPN: true
        )
        // Keep-VPN never started LocalDevVPN, so restore Cellular Data only.
        // `restore_vpn` would open localdevvpn://disable and strand LocalDevVPN.
        XCTAssertEqual(ConnectionJournal.restoreAction(for: on, afterCellularBlink: true), .restoreCellular)
        var failed = BootstrapSession(id: UUID(), startedAt: Date(), phase: .failed, initialSnapshot: on)
        failed.launchedLocalDevVPN = false
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: failed, daemonConnected: false),
            .restoreCellular
        )
        failed.launchedLocalDevVPN = true
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: failed, daemonConnected: false),
            .restoreVPN
        )
    }

    func testAutoHealAfterFailedBlinkEvenIfHadCellularWasStale() {
        let initial = NetworkSnapshot(
            hadWiFi: false,
            hadCellular: false,
            vpnKind: .vpnNoLoopback,
            utunAddress: "10.8.0.2",
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        let session = BootstrapSession(
            id: UUID(),
            startedAt: Date().addingTimeInterval(-40),
            phase: .failed,
            initialSnapshot: initial
        )
        let live = NetworkSnapshot(
            hadWiFi: false,
            hadCellular: false,
            vpnKind: .none,
            utunAddress: nil,
            shouldRestorePreviousVPN: false,
            loopbackReachable: false
        )
        XCTAssertTrue(ConnectionJournal.shouldAutoHeal(session: session, live: live, afterKill: false))
    }

    func testWireGuardHandoffPlan() {
        XCTAssertEqual(
            CellularBlinkPlan.plan(vpnKind: .remoteLoopback, remoteRouteToPeer: true),
            .keepRemoteVPN
        )
        XCTAssertEqual(
            CellularBlinkPlan.plan(vpnKind: .remoteLoopback, remoteRouteToPeer: false).shortcutInput,
            CellularConnectMachine.phase1KeepVPNInput
        )

        let otherVPN = CellularBlinkPlan.plan(vpnKind: .vpnNoLoopback, remoteRouteToPeer: true)
        XCTAssertEqual(otherVPN, .keepRemoteVPN)
        // A remote utun that is not yet a confirmed loopback is still the user's
        // WireGuard tunnel. Keep it instead of opening LocalDevVPN over it.
        XCTAssertEqual(otherVPN.shortcutInput, CellularConnectMachine.phase1KeepVPNInput)
        XCTAssertEqual(
            otherVPN.shortcutInput(builtInLoopbackStarted: true),
            CellularConnectMachine.phase1KeepVPNInput
        )
        // `keepRemoteVPN` does not hand off to LocalDevVPN, so a failed built-in
        // loopback start still keeps the user's WireGuard tunnel.
        XCTAssertEqual(
            otherVPN.shortcutInput(builtInLoopbackStarted: false),
            CellularConnectMachine.phase1KeepVPNInput
        )

        XCTAssertEqual(
            CellularBlinkPlan.plan(vpnKind: .localLoopback, remoteRouteToPeer: false),
            .blinkAndEnableLocalDevVPN
        )
        XCTAssertEqual(
            CellularBlinkPlan.plan(vpnKind: .none, remoteRouteToPeer: false).shortcutInput,
            CellularConnectMachine.phase1Input
        )
    }
}
