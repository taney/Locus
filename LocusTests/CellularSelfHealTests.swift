import AppleArchive
import CryptoKit
import Security
import System
import XCTest
@testable import Locus

final class CellularSelfHealTests: XCTestCase {
    private func snapshot(
        wifi: Bool = false,
        cellular: Bool = true,
        vpn: VPNKind = .none,
        utun: String? = nil,
        restoreVPN: Bool = false,
        loopback: Bool = false
    ) -> NetworkSnapshot {
        NetworkSnapshot(
            hadWiFi: wifi,
            hadCellular: cellular,
            vpnKind: vpn,
            utunAddress: utun,
            shouldRestorePreviousVPN: restoreVPN,
            loopbackReachable: loopback
        )
    }

    private func openWrtSession(
        launchedLocalDevVPN: Bool = false,
        phase: BootstrapPhase = .awaitingBlink,
        startedAt: Date = Date(),
        launchID: UUID? = UUID()
    ) -> BootstrapSession {
        var session = BootstrapSession(
            id: UUID(),
            startedAt: startedAt,
            phase: phase,
            initialSnapshot: snapshot(
                cellular: true,
                vpn: .remoteLoopback,
                utun: "10.8.0.2",
                restoreVPN: true,
                loopback: true
            ),
            launchID: launchID
        )
        session.launchedLocalDevVPN = launchedLocalDevVPN
        session.restoreNetworkBeforeDaemonRetry = !launchedLocalDevVPN
        return session
    }

    func testKeepVPNBlinkRestoresCellularBeforeDaemonRetry() {
        let session = openWrtSession()
        XCTAssertTrue(ConnectionJournal.shouldRestoreNetworkBeforeDaemonRetry(session))
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreCellular
        )
        XCTAssertNotEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: true),
            .restoreVPN
        )
    }

    func testLocalDevVPNHandoffRestoresVPNEvenIfCallbackSnapshotLostRemoteVPN() {
        var session = openWrtSession(launchedLocalDevVPN: true)
        session.restoreNetworkBeforeDaemonRetry = false
        XCTAssertFalse(ConnectionJournal.shouldRestoreNetworkBeforeDaemonRetry(session))
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: true),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreVPN
        )

        // Manual Shortcuts launch: stage=blinked arrives after td-home is already
        // disconnected and Cellular Data is already off.
        session.initialSnapshot = snapshot(cellular: false, vpn: .none)
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: true),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreVPN
        )
    }

    func testManualBlinkSessionRequestsRestoreVPN() {
        let live = snapshot(cellular: false, vpn: .localLoopback, utun: "10.7.0.2", loopback: true)
        let session = ConnectionJournal.manualBlinkSession(from: live)
        XCTAssertEqual(session.phase, .connectingDaemon)
        XCTAssertEqual(session.launchedLocalDevVPN, true)
        XCTAssertEqual(session.restoreNetworkBeforeDaemonRetry, false)
        XCTAssertTrue(session.initialSnapshot.shouldRestorePreviousVPN)
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: true),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(for: session, daemonConnected: false),
            .restoreVPN
        )
        XCTAssertFalse(ConnectionJournal.shouldRestoreNetworkBeforeDaemonRetry(session))
    }

    func testExplicitLocationSelectionCanStartConnectWhenDaemonIsAsleep() {
        XCTAssertFalse(
            TeleportHandshakePolicy.shouldTeleportAfterConnectReturns(
                daemonReady: false,
                shortcutInFlight: false,
                simulationActive: false
            )
        )
        XCTAssertTrue(
            TeleportHandshakePolicy.shouldTeleportAfterConnectReturns(
                daemonReady: true,
                shortcutInFlight: false,
                simulationActive: false
            )
        )
        XCTAssertTrue(
            CellularConnectRetryPolicy.shouldAutoStartPhase1(
                userInitiated: true,
                lastAttemptFailed: false
            )
        )
        XCTAssertFalse(TeleportHandshakePolicy.shouldAttemptTeleport(daemonReady: false))
    }

    func testRestoreVPNWhenLocalDevVPNIsCurrentlyActiveEvenIfFlagMissing() {
        var session = openWrtSession(launchedLocalDevVPN: false)
        session.launchedLocalDevVPN = nil
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: false
            ),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: true,
                locationSet: true
            ),
            .restoreCellular
        )
    }

    func testOpenWrtKeepVPNDoesNotSelectRestoreVPNFromSnapshotAlone() {
        let live = snapshot(vpn: .vpnNoLoopback, utun: "10.8.0.2", restoreVPN: true)
        XCTAssertEqual(ConnectionJournal.restoreAction(for: live, afterCellularBlink: true), .restoreCellular)
        XCTAssertNotEqual(RestoreAction.restoreVPN.rawValue, "restore_remote_vpn")
        XCTAssertEqual(RestoreAction.restoreCellular.rawValue, "restore_cellular")
        XCTAssertEqual(RestoreAction.restoreVPN.rawValue, "restore_vpn")
    }

    func testColdLaunchClearsJournalWhenCellularOrWiFiIsAlreadyUp() {
        let previous = UUID()
        let current = UUID()
        let session = openWrtSession(phase: .awaitingBlink, launchID: previous)
        XCTAssertEqual(
            ConnectionJournal.reconcileOnLaunch(
                session: session,
                live: snapshot(cellular: true, vpn: .remoteLoopback, loopback: true),
                currentLaunchID: current
            ),
            .clear
        )
        XCTAssertEqual(
            ConnectionJournal.reconcileOnLaunch(
                session: session,
                live: snapshot(wifi: true, cellular: false),
                currentLaunchID: current
            ),
            .clear
        )
    }

    func testColdLaunchRestoresCellularWhenRadiosAreActuallyOff() {
        let session = openWrtSession(phase: .connectingDaemon, launchID: UUID())
        XCTAssertEqual(
            ConnectionJournal.reconcileOnLaunch(
                session: session,
                live: snapshot(wifi: false, cellular: false, vpn: .vpnNoLoopback),
                currentLaunchID: UUID()
            ),
            .restoreNetwork
        )
    }

    func testSameProcessLaunchDoesNotReconcileAwayAnInFlightBlink() {
        let launch = UUID()
        let session = openWrtSession(phase: .awaitingBlink, launchID: launch)
        XCTAssertEqual(
            ConnectionJournal.reconcileOnLaunch(
                session: session,
                live: snapshot(wifi: false, cellular: false),
                currentLaunchID: launch
            ),
            .none
        )
    }

    func testDoesNotSynthesizeBlinkedWhileShortcutStillRunning() {
        let launched = Date()
        let session = openWrtSession(phase: .awaitingBlink)
        XCTAssertFalse(
            ConnectionJournal.shouldSynthesizeBlinkedOnBecameActive(
                machineArmed: true,
                session: session,
                live: snapshot(cellular: true, vpn: .remoteLoopback, loopback: true),
                shortcutLaunchedAt: launched,
                now: launched.addingTimeInterval(0.4)
            )
        )
        XCTAssertFalse(
            ConnectionJournal.shouldSynthesizeBlinkedOnBecameActive(
                machineArmed: true,
                session: session,
                live: snapshot(cellular: true),
                shortcutLaunchedAt: launched,
                now: launched.addingTimeInterval(5)
            )
        )
    }

    func testSynthesizesBlinkedOnlyAfterBlinkActuallyTurnedCellularOff() {
        let launched = Date().addingTimeInterval(-3)
        let session = openWrtSession(phase: .awaitingBlink)
        XCTAssertTrue(
            ConnectionJournal.shouldSynthesizeBlinkedOnBecameActive(
                machineArmed: true,
                session: session,
                live: snapshot(wifi: false, cellular: false, vpn: .vpnNoLoopback),
                shortcutLaunchedAt: launched
            )
        )
        var restoring = session
        restoring.phase = .awaitingRestore
        XCTAssertFalse(
            ConnectionJournal.shouldSynthesizeBlinkedOnBecameActive(
                machineArmed: true,
                session: restoring,
                live: snapshot(wifi: false, cellular: false),
                shortcutLaunchedAt: launched
            )
        )
    }

    func testWatchdogTreatsMissingBlinkCallbackAsBlinkedWhenCellularIsOff() {
        var session = openWrtSession(
            phase: .awaitingBlink,
            startedAt: Date().addingTimeInterval(-32)
        )
        session.awaitingCallbackSince = Date().addingTimeInterval(-30)
        XCTAssertEqual(
            ConnectionJournal.watchdogAction(
                session: session,
                live: snapshot(wifi: false, cellular: false, vpn: .vpnNoLoopback)
            ),
            .treatAsBlinked
        )
    }

    func testWatchdogDoesNotFireBeforeBlinkDeadline() {
        var session = openWrtSession(phase: .awaitingBlink)
        session.awaitingCallbackSince = Date()
        XCTAssertEqual(
            ConnectionJournal.watchdogAction(
                session: session,
                live: snapshot(wifi: false, cellular: false)
            ),
            .none
        )
    }

    func testWatchdogFinishesRestoreLocallyWhenNetworkAlreadyBack() {
        var session = openWrtSession(phase: .awaitingRestore)
        session.awaitingCallbackSince = Date().addingTimeInterval(-24)
        XCTAssertEqual(
            ConnectionJournal.watchdogAction(
                session: session,
                live: snapshot(cellular: true, vpn: .remoteLoopback, loopback: true)
            ),
            .finishLocally
        )
    }

    func testWatchdogRestoresCellularWhenRestoreCallbackNeverArrivesAndRadioIsOff() {
        var session = openWrtSession(phase: .awaitingRestore)
        session.awaitingCallbackSince = Date().addingTimeInterval(-24)
        XCTAssertEqual(
            ConnectionJournal.watchdogAction(
                session: session,
                live: snapshot(wifi: false, cellular: false)
            ),
            .restoreNetwork
        )
    }

    func testWatchdogRetriesDaemonWhenBlinkTimesOutButNetworkIsAlreadyUp() {
        var session = openWrtSession(phase: .awaitingBlink)
        session.awaitingCallbackSince = Date().addingTimeInterval(-30)
        XCTAssertEqual(
            ConnectionJournal.watchdogAction(
                session: session,
                live: snapshot(cellular: true, vpn: .remoteLoopback, loopback: true)
            ),
            .retryDaemon
        )
    }

    func testLocalDevVPNWaitIgnoresOpenWrtLoopbackPath() {
        XCTAssertFalse(
            ConnectionJournal.localLoopbackIsReady(
                localDevVPNConnected: false,
                vpnKind: .remoteLoopback,
                builtInConnected: false
            )
        )
        XCTAssertFalse(
            ConnectionJournal.localLoopbackIsReady(
                localDevVPNConnected: false,
                vpnKind: .vpnNoLoopback,
                builtInConnected: false
            )
        )
        XCTAssertTrue(
            ConnectionJournal.localLoopbackIsReady(
                localDevVPNConnected: true,
                vpnKind: .localLoopback,
                builtInConnected: false
            )
        )
        XCTAssertTrue(
            ConnectionJournal.localLoopbackIsReady(
                localDevVPNConnected: false,
                vpnKind: .none,
                builtInConnected: true
            )
        )
    }

    func testBlinkDaemonRestoreDoneStillReachesIdle() {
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

    func testBundledRestoreVPNTurnsOffLocalDevVPNOnDemand() throws {
        let bundle = Bundle(for: SmartConnectController.self)
        for name in ["Locus Cellular Connect", "Locus OpenWrt Handoff"] {
            let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "shortcut"))
            let data = try Data(contentsOf: url)
            XCTAssertTrue(data.starts(with: Data("AEA1".utf8)), "\(name) must be an AEA1 signed shortcut")
            let workflow = try shortcutWorkflowPlist(fromSignedShortcut: url)
            let plist = try XCTUnwrap(workflow as? [String: Any])
            let actions = try XCTUnwrap(plist["WFWorkflowActions"] as? [[String: Any]])
            let operations = actions.compactMap { action -> String? in
                guard action["WFWorkflowActionIdentifier"] as? String == "is.workflow.actions.vpn.set" else { return nil }
                let params = action["WFWorkflowActionParameters"] as? [String: Any]
                return params?["WFVPNOperation"] as? String
            }
            XCTAssertEqual(
                operations,
                ["Set On Demand", "Disconnect", "Set On Demand", "Set On Demand", "Disconnect", "Set On Demand", "Disconnect"],
                name
            )
            let onDemandValues = actions.compactMap { action -> Bool? in
                let params = action["WFWorkflowActionParameters"] as? [String: Any]
                guard params?["WFVPNOperation"] as? String == "Set On Demand" else { return nil }
                return params?["WFOnDemandValue"] as? Bool
            }
            XCTAssertEqual(onDemandValues, [false, true, false, false], name)
            XCTAssertFalse(operations.contains("Connect"), name)
            let disableIndex = try XCTUnwrap(actions.firstIndex {
                ($0["WFWorkflowActionParameters"] as? [String: Any])?["WFInput"] as? String
                    == "localdevvpn://disable?scheme=shortcuts"
            })
            let disconnectIndex = try XCTUnwrap(actions.firstIndex {
                ($0["WFWorkflowActionParameters"] as? [String: Any])?["WFVPNOperation"] as? String == "Disconnect"
            })
            XCTAssertLessThan(disconnectIndex, disableIndex, name)

            let delays = actions.compactMap { action -> Double? in
                guard action["WFWorkflowActionIdentifier"] as? String == "is.workflow.actions.delay" else { return nil }
                let params = action["WFWorkflowActionParameters"] as? [String: Any]
                if let value = params?["WFDelayTime"] as? Double { return value }
                if let value = params?["WFDelayTime"] as? Int { return Double(value) }
                return nil
            }
            XCTAssertFalse(delays.isEmpty, name)
            XCTAssertTrue(delays.allSatisfy { $0 == 2 }, "\(name) delays: \(delays)")

            let restoreVPNIndex = try XCTUnwrap(actions.firstIndex {
                ($0["WFWorkflowActionParameters"] as? [String: Any])?["WFCondition"] != nil
                    && String(describing: $0["WFWorkflowActionParameters"] ?? "").contains("restore_vpn")
            }, name)
            let restoreVPNActions = actions.suffix(from: restoreVPNIndex)
            let firstRestoreVPN = try XCTUnwrap(restoreVPNActions.first {
                $0["WFWorkflowActionIdentifier"] as? String == "is.workflow.actions.vpn.set"
            }, name)
            let firstParams = try XCTUnwrap(firstRestoreVPN["WFWorkflowActionParameters"] as? [String: Any], name)
            XCTAssertEqual(firstParams["WFVPNOperation"] as? String, "Set On Demand", name)
            XCTAssertEqual(firstParams["WFOnDemandValue"] as? Bool, false, name)
            let vpnName = String(describing: firstParams["WFVPN"] ?? firstParams)
            XCTAssertTrue(vpnName.contains("td-home"), "\(name) restore_vpn first VPN action: \(vpnName)")
        }

        let cellular = try Data(contentsOf: XCTUnwrap(bundle.url(forResource: "Locus Cellular Connect", withExtension: "shortcut")))
        let handoff = try Data(contentsOf: XCTUnwrap(bundle.url(forResource: "Locus OpenWrt Handoff", withExtension: "shortcut")))
        XCTAssertEqual(cellular, handoff)
        XCTAssertEqual(
            SHA256.hash(data: cellular).map { String(format: "%02x", $0) }.joined(),
            "601abfc63e8aec9a58f0b7ae17027fb01796a4161c9bc4939d2c6a00847b063f"
        )
    }

    func testFailedRestoreDoesNotAutoRestartPhase1OrKeepHandoffOverlay() {
        XCTAssertFalse(
            CellularConnectRetryPolicy.shouldAutoStartPhase1(
                userInitiated: false,
                lastAttemptFailed: true
            )
        )
        XCTAssertTrue(
            CellularConnectRetryPolicy.shouldAutoStartPhase1(
                userInitiated: true,
                lastAttemptFailed: true
            )
        )
        XCTAssertTrue(
            CellularConnectRetryPolicy.shouldAutoStartPhase1(
                userInitiated: false,
                lastAttemptFailed: false
            )
        )
        XCTAssertFalse(
            CellularConnectRetryPolicy.handoffOverlayVisible(
                phase: .failed,
                cellularOff: false,
                networkUp: true
            )
        )
        XCTAssertFalse(
            CellularConnectRetryPolicy.handoffOverlayVisible(
                phase: .idle,
                cellularOff: false,
                networkUp: true
            )
        )
        XCTAssertTrue(
            CellularConnectRetryPolicy.handoffOverlayVisible(
                phase: .awaitingRestore,
                cellularOff: true,
                networkUp: false
            )
        )
        XCTAssertFalse(
            CellularConnectRetryPolicy.handoffOverlayVisible(
                phase: .awaitingRestore,
                cellularOff: false,
                networkUp: true
            )
        )
        XCTAssertFalse(
            CellularConnectRetryPolicy.handoffOverlayVisible(
                phase: .connectingDaemon,
                cellularOff: false,
                networkUp: true
            )
        )
    }

    func testBundledShortcutFilenamesMatchTheNameLocusInvokes() throws {
        XCTAssertEqual(CellularConnectMachine.defaultShortcutName, "Locus Cellular Connect")
        let bundle = Bundle(for: SmartConnectController.self)
        for name in ["Locus Cellular Connect", "Locus OpenWrt Handoff"] {
            let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "shortcut"), name)
            XCTAssertEqual(url.deletingPathExtension().lastPathComponent, name)
            XCTAssertFalse(url.lastPathComponent.contains("-"), name)
            let data = try Data(contentsOf: url)
            XCTAssertTrue(data.starts(with: Data("AEA1".utf8)), name)
        }
        XCTAssertNil(bundle.url(forResource: "Locus-Cellular-Connect", withExtension: "shortcut"))
        XCTAssertNil(bundle.url(forResource: "Locus-OpenWrt-Handoff", withExtension: "shortcut"))
        let runURL = try XCTUnwrap(
            CellularConnectMachine.shortcutRunURL(
                name: CellularConnectMachine.defaultShortcutName,
                input: RestoreAction.restoreVPN.rawValue
            )
        )
        XCTAssertEqual(
            URLComponents(url: runURL, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "name" })?
                .value,
            "Locus Cellular Connect"
        )
    }

    func testExistingShortcutInputsStayCompatible() {
        XCTAssertEqual(CellularConnectMachine.phase1Input, "phase1")
        XCTAssertEqual(CellularConnectMachine.phase1KeepVPNInput, "phase1_keep_vpn")
        XCTAssertEqual(RestoreAction.restoreCellular.rawValue, "restore_cellular")
        XCTAssertEqual(RestoreAction.restoreVPN.rawValue, "restore_vpn")
        XCTAssertEqual(
            CellularBlinkPlan.plan(vpnKind: .remoteLoopback, remoteRouteToPeer: true, daemonReady: true).shortcutInput,
            "phase1_keep_vpn"
        )
    }

    func testVPNOffWithoutUtunIsNotClassifiedAsOpenWrt() {
        let snapshot = NetworkStateInspector.classify(
            interfaces: [
                InterfaceRecord(name: "pdp_ip0", address: "10.20.30.40", family: AF_INET),
            ],
            loopbackReachable: true,
            restorePreviousVPN: true
        )
        XCTAssertEqual(snapshot.vpnKind, .none)
        XCTAssertEqual(snapshot.badge, "Cellular • No Loopback")
        XCTAssertFalse(ConnectionJournal.remoteVPNWasUp(snapshot))
    }

    func testDaemonAsleepOnOpenWrtEscalatesToLocalDevVPN() {
        XCTAssertEqual(
            CellularBlinkPlan.plan(
                vpnKind: .remoteLoopback,
                remoteRouteToPeer: true,
                daemonReady: false
            ).shortcutInput,
            "phase1"
        )
        XCTAssertEqual(
            CellularBlinkPlan.plan(
                vpnKind: .vpnNoLoopback,
                remoteRouteToPeer: true,
                daemonReady: false,
                keepVPNBlinkFailed: true
            ).shortcutInput,
            "phase1"
        )
    }

    func testConnectDoesNotTeleportWhileDaemonAsleepOrShortcutInFlight() {
        XCTAssertFalse(TeleportHandshakePolicy.shouldAttemptTeleport(daemonReady: false))
        XCTAssertTrue(TeleportHandshakePolicy.shouldAttemptTeleport(daemonReady: true))
        XCTAssertFalse(
            TeleportHandshakePolicy.shouldTeleportAfterConnectReturns(
                daemonReady: false,
                shortcutInFlight: false,
                simulationActive: false
            )
        )
        XCTAssertFalse(
            TeleportHandshakePolicy.shouldTeleportAfterConnectReturns(
                daemonReady: true,
                shortcutInFlight: true,
                simulationActive: false
            )
        )
        XCTAssertTrue(
            TeleportHandshakePolicy.shouldTeleportAfterConnectReturns(
                daemonReady: true,
                shortcutInFlight: false,
                simulationActive: false
            )
        )
    }

    func testAsleepDaemonAfterBlinkRestoresCellularBeforeDroppingLocalDevVPN() {
        let session = openWrtSession(launchedLocalDevVPN: true)
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: true,
                locationSet: false
            ),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: true,
                locationSet: true
            ),
            .restoreVPN
        )
    }

    func testPhase1RestoresCellularUntilLocationThenRestoresVPN() {
        var session = openWrtSession(launchedLocalDevVPN: true)
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: true,
                locationSet: false
            ),
            .restoreCellular
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: true,
                locationSet: true
            ),
            .restoreVPN
        )
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: false,
                locationSet: false
            ),
            .restoreVPN
        )
        XCTAssertTrue(
            ConnectionJournal.shouldRestoreRemoteVPNAfterLocation(
                launchedLocalDevVPN: true,
                simulationActive: true
            )
        )
        XCTAssertFalse(
            ConnectionJournal.shouldRestoreRemoteVPNAfterLocation(
                launchedLocalDevVPN: true,
                simulationActive: false
            )
        )
        session.launchedLocalDevVPN = false
        session.restoreNetworkBeforeDaemonRetry = true
        XCTAssertEqual(
            ConnectionJournal.restoreActionAfterBlink(
                for: session,
                daemonConnected: true,
                locationSet: true
            ),
            .restoreCellular
        )
    }

    func testMakeSessionPersistsLaunchIdentifier() {
        let launch = UUID()
        let session = ConnectionJournal.makeSession(
            from: snapshot(vpn: .remoteLoopback, loopback: true),
            launchID: launch
        )
        XCTAssertEqual(session.launchID, launch)
        XCTAssertEqual(session.phase, .awaitingBlink)
        XCTAssertNotNil(session.awaitingCallbackSince)
    }

    func testOpenWrtPathReadyIsNotDaemonReadyOrSpoofSuccess() {
        XCTAssertFalse(
            TeleportHandshakePolicy.daemonRetrySucceeded(
                daemonReady: false,
                hasPendingTeleport: true,
                simulationActive: false
            )
        )
        XCTAssertFalse(
            TeleportHandshakePolicy.daemonRetrySucceeded(
                daemonReady: true,
                hasPendingTeleport: true,
                simulationActive: false
            )
        )
        XCTAssertTrue(
            TeleportHandshakePolicy.daemonRetrySucceeded(
                daemonReady: true,
                hasPendingTeleport: true,
                simulationActive: true
            )
        )
        XCTAssertTrue(
            TeleportHandshakePolicy.daemonRetrySucceeded(
                daemonReady: true,
                hasPendingTeleport: false,
                simulationActive: false
            )
        )
    }

    func testDoneCallbackIsNotDroppedAfterBlinked() {
        let blinkedAt = Date()
        XCTAssertFalse(
            TeleportHandshakePolicy.shouldDropDuplicateCallback(
                stage: "done",
                lastStage: "blinked",
                lastAt: blinkedAt,
                now: blinkedAt.addingTimeInterval(0.2)
            )
        )
        XCTAssertTrue(
            TeleportHandshakePolicy.shouldDropDuplicateCallback(
                stage: "done",
                lastStage: "done",
                lastAt: blinkedAt,
                now: blinkedAt.addingTimeInterval(0.2)
            )
        )
        XCTAssertTrue(TeleportHandshakePolicy.shouldQueueCallback(handshakeInFlight: true))
        XCTAssertFalse(TeleportHandshakePolicy.shouldQueueCallback(handshakeInFlight: false))
    }

    func testSearchTeleportDoesNotReportSuccessWithoutSimulateLocation() {
        XCTAssertEqual(
            TeleportHandshakePolicy.statusLabel(
                isConnecting: false,
                needsHeal: false,
                daemonReady: false,
                pathReady: true,
                badge: "Cellular • OpenWrt VPN"
            ),
            "Cellular • OpenWrt VPN · daemon asleep"
        )
        XCTAssertEqual(
            TeleportHandshakePolicy.statusLabel(
                isConnecting: false,
                needsHeal: true,
                daemonReady: false,
                pathReady: true,
                badge: "Cellular • OpenWrt VPN"
            ),
            "Needs Heal"
        )
        XCTAssertFalse(
            TeleportHandshakePolicy.daemonRetrySucceeded(
                daemonReady: false,
                hasPendingTeleport: true,
                simulationActive: true
            )
        )
    }

    func testForegroundRestoreWaitsDuringGracePeriod() {
        var session = openWrtSession(launchedLocalDevVPN: true, phase: .awaitingRestore)
        session.awaitingCallbackSince = Date().addingTimeInterval(-4)
        session.restoreShortcutInput = RestoreAction.restoreVPN.rawValue
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(wifi: false, cellular: false)
            ),
            .none
        )
    }

    func testForegroundRestoreRerunsRestoreWhenCellularStaysOff() {
        var session = openWrtSession(launchedLocalDevVPN: true, phase: .awaitingRestore)
        session.awaitingCallbackSince = Date().addingTimeInterval(-16)
        session.restoreShortcutInput = RestoreAction.restoreCellular.rawValue
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(wifi: false, cellular: false)
            ),
            .restoreNetwork
        )
        session.restoreRetryCount = 2
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(wifi: false, cellular: false)
            ),
            .none
        )
    }

    func testForegroundRestoreRetriesVPNWhenPreviousWireGuardNeverCameBack() {
        var session = openWrtSession(launchedLocalDevVPN: true, phase: .awaitingRestore)
        session.awaitingCallbackSince = Date().addingTimeInterval(-16)
        session.restoreShortcutInput = RestoreAction.restoreVPN.rawValue
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(cellular: true, vpn: .localLoopback, loopback: true)
            ),
            .restoreNetwork
        )
        session.restoreRetryCount = 1
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(cellular: true, vpn: .localLoopback, loopback: true)
            ),
            .finishLocally
        )
    }

    func testForegroundRestoreFinishesLocallyWhenNetworkAndVPNAreBack() {
        var session = openWrtSession(launchedLocalDevVPN: true, phase: .awaitingRestore)
        session.awaitingCallbackSince = Date().addingTimeInterval(-16)
        session.restoreShortcutInput = RestoreAction.restoreVPN.rawValue
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(cellular: true, vpn: .remoteLoopback, loopback: true)
            ),
            .finishLocally
        )
        session.restoreShortcutInput = RestoreAction.restoreCellular.rawValue
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(cellular: true, vpn: .localLoopback, loopback: true)
            ),
            .finishLocally
        )
    }

    func testManualBlinkForegroundRetriesRestoreVPNWhenWireGuardIsStillDown() {
        var session = ConnectionJournal.manualBlinkSession(
            from: snapshot(cellular: true, vpn: .localLoopback, loopback: true)
        )
        session.phase = .awaitingRestore
        session.awaitingCallbackSince = Date().addingTimeInterval(-16)
        session.restoreShortcutInput = RestoreAction.restoreVPN.rawValue
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(cellular: true, vpn: .localLoopback, loopback: true)
            ),
            .restoreNetwork
        )
        XCTAssertEqual(
            BootstrapStageMachine.reduce(phase: .awaitingRestore, event: .stageDone),
            .idle
        )
        XCTAssertNotEqual(
            BootstrapStageMachine.reduce(phase: .idle, event: .stageDone),
            .awaitingBlink
        )
    }

    func testForegroundRestoreIgnoresOtherPhases() {
        var session = openWrtSession(phase: .awaitingBlink)
        session.awaitingCallbackSince = Date().addingTimeInterval(-30)
        XCTAssertEqual(
            ConnectionJournal.foregroundRestoreAction(
                session: session,
                live: snapshot(wifi: false, cellular: false)
            ),
            .none
        )
    }

    private func shortcutWorkflowPlist(fromSignedShortcut url: URL) throws -> Any {
        let encrypted = try XCTUnwrap(
            ArchiveByteStream.fileStream(
                path: FilePath(url.path),
                mode: .readOnly,
                options: [],
                permissions: FilePermissions(rawValue: 0o644)
            )
        )
        defer { try? encrypted.close() }

        let context = try XCTUnwrap(ArchiveEncryptionContext(from: encrypted))
        let authData = try XCTUnwrap(context.authData)
        let auth = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: authData, options: [], format: nil) as? [String: Any]
        )
        let chain = try XCTUnwrap(auth["SigningCertificateChain"] as? [Data])
        let leaf = try XCTUnwrap(chain.first)
        let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, leaf as CFData))
        let key = try XCTUnwrap(SecCertificateCopyKey(certificate))
        var keyError: Unmanaged<CFError>?
        let keyData = try XCTUnwrap(SecKeyCopyExternalRepresentation(key, &keyError) as Data?)
        try context.setSigningPublicKey(P256.Signing.PublicKey(x963Representation: keyData))

        let decrypted = try XCTUnwrap(
            ArchiveByteStream.decryptionStream(readingFrom: encrypted, encryptionContext: context)
        )
        defer { try? decrypted.close() }

        let extractDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("locus-shortcut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: extractDirectory) }

        let decoder = try XCTUnwrap(ArchiveStream.decodeStream(readingFrom: decrypted))
        let extractor = try XCTUnwrap(ArchiveStream.extractStream(extractingTo: FilePath(extractDirectory.path)))
        _ = try ArchiveStream.process(readingFrom: decoder, writingTo: extractor)
        try extractor.close()
        try decoder.close()
        let workflowURL = extractDirectory.appendingPathComponent("Shortcut.wflow")
        let workflowData = try Data(contentsOf: workflowURL)
        return try PropertyListSerialization.propertyList(from: workflowData, options: [], format: nil)
    }
}
