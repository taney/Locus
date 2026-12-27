import Combine
import Foundation
import UIKit

@MainActor
final class SmartConnectController: ObservableObject {
    @Published var machine = CellularConnectMachine()
    @Published var shortcutName: String
    @Published var statusMessage: String?
    @Published var loopbackReady = false
    @Published var loopbackPathReady = false
    @Published var isConnecting = false
    @Published var autoConnectOnLaunch = false
    @Published var restorePreviousVPN = false
    @Published var snapshot = NetworkSnapshot(
        hadWiFi: false,
        hadCellular: false,
        vpnKind: .none,
        utunAddress: nil,
        shouldRestorePreviousVPN: false,
        loopbackReachable: false
    )
    @Published var journalPhase: BootstrapPhase = .idle
    @Published var needsHeal = false

    let pathObserver = NetworkPathObserver()

    private var handshakeInFlight = false
    private var lastConnectCallback: Date?
    private var lastConnectStage: String?
    private var queuedConnectStages: [String?] = []
    private var didAutoConnect = false
    private var didLaunchHeal = false
    private var healInFlight = false
    /// Set after a failed blink / restore so foreground and auto-connect cannot
    /// launch `phase1` again. A manual Connect clears it.
    private var lastCellularAttemptFailed = false
    private var keepVPNBlinkFailed = false
    private var pendingRemoteVPNRestore = UserDefaults.standard.bool(forKey: SmartConnectController.pendingRemoteVPNRestoreKey)
    private static let pendingRemoteVPNRestoreKey = "locus.pendingRemoteVPNRestore"
    private var pathCancellable: AnyCancellable?
    private var activeSession: BootstrapSession?
    /// Set when the daemon retry failed, so `stage=done` can keep Needs Heal after Cellular Data is restored.
    private var tunnelFailedBeforeRestore = false
    private var shortcutLaunchedAt: Date?
    /// Set when Stop relaunches `restore_vpn` to put `td-home` back. That path has no journal.
    private var stopRestoreLaunchedAt: Date?
    private var stopRestoreRetried = false
    private var watchdogTask: Task<Void, Never>?
    private let launchID = ProcessLaunch.rotate()
    private weak var boundVPN: LoopbackVPNController?
    private weak var boundSession: SpoofSession?
    private weak var boundPairing: PairingStore?

    init() {
        let storedName = CellularConnectMachine.storedShortcutName()
        shortcutName = storedName
        machine.shortcutName = storedName
        autoConnectOnLaunch = SmartConnectMachine.autoConnectEnabled(hasPairingFile: false)
        restorePreviousVPN = NetworkStateInspector.restorePreviousVPNEnabled()
        activeSession = ConnectionJournal.load()
        journalPhase = activeSession?.phase ?? .idle
        pathCancellable = pathObserver.$path
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if let vpn = self.boundVPN {
                    Task { await self.refreshLoopback(vpn: vpn) }
                } else {
                    self.objectWillChange.send()
                }
            }
    }

    var path: NetworkPathKind { pathObserver.path }

    /// True from the moment Locus launches the blink Shortcut until `stage=done`
    /// (or the watchdog / self-heal) finishes the restore. While this is set,
    /// Cellular Data may be off, so the map must not fetch tiles or search.
    var cellularHandoffInProgress: Bool {
        CellularConnectRetryPolicy.handoffOverlayVisible(
            phase: journalPhase,
            cellularOff: ConnectionJournal.cellularIsOff(snapshot),
            networkUp: ConnectionJournal.networkIsUp(snapshot)
        )
    }

    var statusLabel: String {
        TeleportHandshakePolicy.statusLabel(
            isConnecting: isConnecting,
            needsHeal: needsHeal,
            daemonReady: loopbackReady,
            pathReady: loopbackPathReady,
            badge: snapshot.badge
        )
    }

    func refreshAutoConnectDefault(hasPairingFile: Bool) {
        if UserDefaults.standard.object(forKey: SmartConnectMachine.autoConnectKey) == nil {
            autoConnectOnLaunch = hasPairingFile
        }
    }

    func setAutoConnect(_ enabled: Bool) {
        autoConnectOnLaunch = enabled
        SmartConnectMachine.setAutoConnectEnabled(enabled)
    }

    func setRestorePreviousVPN(_ enabled: Bool) {
        restorePreviousVPN = enabled
        NetworkStateInspector.setRestorePreviousVPN(enabled)
    }

    func updateShortcutName(_ name: String) {
        shortcutName = name
        machine.shortcutName = name
        CellularConnectMachine.setShortcutName(name)
    }

    func openShortcutsApp() {
        UIApplication.shared.open(CellularConnectMachine.shortcutsAppURL)
    }

    func bundledShortcutURL(named fileName: String) -> URL? {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension.isEmpty ? "shortcut" : (fileName as NSString).pathExtension
        return Bundle.main.url(forResource: base, withExtension: ext)
            ?? Bundle.main.url(forResource: fileName, withExtension: nil)
    }

    func refreshLoopback(vpn: LoopbackVPNController) async {
        vpn.refreshExternal()
        let outcome = await LoopbackProbe.probe()
        // Path can be up (OpenWrt RST / local VPN) while remotepairingd is asleep.
        loopbackPathReady = outcome.pathReady
            || LocalDevVPN.isConnected
            || vpn.builtInState.isConnected
        loopbackReady = outcome.daemonReady
        snapshot = NetworkStateInspector.snapshot(
            loopbackReachable: loopbackPathReady,
            path: path,
            restorePreviousVPN: restorePreviousVPN
        )
    }

    func autoConnectIfNeeded(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        bind(vpn: vpn, session: session, pairing: pairing)
        refreshAutoConnectDefault(hasPairingFile: pairing.hasPairingFile)
        await healIfNeeded(vpn: vpn, session: session, pairing: pairing, afterKill: !didLaunchHeal)
        didLaunchHeal = true
        guard autoConnectOnLaunch, pairing.hasPairingFile, !didAutoConnect else { return }
        didAutoConnect = true
        await refreshLoopback(vpn: vpn)
        // Launch may finish an already-ready tunnel. It must not open Shortcuts
        // or LocalDevVPN by itself.
        guard loopbackReady else { return }
        await connect(vpn: vpn, session: session, pairing: pairing, userInitiated: false)
    }

    func healIfNeeded(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore,
        afterKill: Bool
    ) async {
        bind(vpn: vpn, session: session, pairing: pairing)
        guard !healInFlight else { return }
        healInFlight = true
        defer { healInFlight = false }

        await refreshLoopback(vpn: vpn)
        guard var stored = ConnectionJournal.load(), ConnectionJournal.isUnfinished(stored) else {
            if !lastCellularAttemptFailed {
                needsHeal = false
            }
            return
        }

        switch ConnectionJournal.reconcileOnLaunch(session: stored, live: snapshot, currentLaunchID: launchID) {
        case .clear:
            clearJournal()
            needsHeal = false
            return
        case .restoreNetwork:
            needsHeal = true
            statusMessage = "Cellular Data was left off. Restoring network…"
            stored.launchID = launchID
            await runRestore(for: stored)
            return
        case .none:
            break
        }

        if ConnectionJournal.shouldClearStale(session: stored, live: snapshot) {
            clearJournal()
            needsHeal = false
            return
        }

        if await runWatchdogIfNeeded(vpn: vpn, session: session, pairing: pairing) {
            return
        }

        if ConnectionJournal.shouldAutoHeal(session: stored, live: snapshot, afterKill: afterKill) {
            needsHeal = true
            statusMessage = "Cellular Data was left off. Restoring network…"
            await runRestore(for: stored)
            return
        }

        needsHeal = stored.phase == .failed
        activeSession = stored
        journalPhase = stored.phase
    }

    func restartAndHeal(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        bind(vpn: vpn, session: session, pairing: pairing)
        LocationEngine.reset()
        if session.isSpoofing {
            session.stop(pairing: pairing)
        }
        await refreshLoopback(vpn: vpn)
        if let stored = ConnectionJournal.load(),
           ConnectionJournal.shouldAutoHeal(session: stored, live: snapshot, afterKill: true)
            || ConnectionJournal.cellularIsOff(snapshot) {
            await runRestore(for: stored)
        }
        clearJournal()
        needsHeal = false
        machine.reset()
        lastCellularAttemptFailed = false
        await connect(vpn: vpn, session: session, pairing: pairing, userInitiated: true)
    }

    func connect(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore,
        userInitiated: Bool = true
    ) async {
        guard CellularConnectRetryPolicy.shouldAutoStartPhase1(
            userInitiated: userInitiated,
            lastAttemptFailed: lastCellularAttemptFailed
        ) else {
            needsHeal = true
            statusMessage = "Connect failed. Tap Connect to try again."
            return
        }
        if userInitiated {
            lastCellularAttemptFailed = false
        }
        guard !isConnecting else { return }
        bind(vpn: vpn, session: session, pairing: pairing)
        await refreshLoopback(vpn: vpn)

        if let stored = ConnectionJournal.load(), ConnectionJournal.isUnfinished(stored) {
            switch ConnectionJournal.reconcileOnLaunch(session: stored, live: snapshot, currentLaunchID: launchID) {
            case .clear:
                clearJournal()
            case .restoreNetwork:
                statusMessage = "Cellular Data was left off. Restoring network…"
                await runRestore(for: stored)
                return
            case .none:
                // A second Connect while the blink Shortcut is still running must not
                // start another blink. After the first pass, OpenWrt can read as
                // `Cellular • VPN`, and a new blink used to send `phase1`, which opens
                // LocalDevVPN and disables td-home.
                if stored.launchID == launchID,
                   stored.phase == .awaitingBlink || stored.phase == .connectingDaemon || stored.phase == .awaitingRestore,
                   Date().timeIntervalSince(stored.startedAt) < ConnectionJournal.stallTimeout {
                    statusMessage = "Cellular connect is already running. Waiting for the Shortcut to finish…"
                    return
                }
            }
        }

        isConnecting = true
        statusMessage = nil
        defer { isConnecting = false }

        await refreshLoopback(vpn: vpn)
        var action = SmartConnectMachine.decide(daemonReady: loopbackReady, path: path)
        // A connected WireGuard tunnel can make NWPathMonitor report `.other`.
        // If Cellular is the only radio, still run the blink instead of opening
        // LocalDevVPN while WireGuard holds the VPN slot.
        if action == .startVPNOnly, path != .wifi, snapshot.hadCellular, !snapshot.hadWiFi {
            action = .runCellularShortcut
        }

        switch action {
        case .alreadyReady:
            machine.reset()
            clearJournal()
            await finishHandshake(session: session, pairing: pairing, requireArmed: false)
        case .startVPNOnly:
            await startVPNOnly(vpn: vpn, session: session, pairing: pairing)
        case .runCellularShortcut:
            await runCellularShortcut(vpn: vpn, session: session, pairing: pairing)
        }
    }

    func handleOpenURL(_ url: URL, session: SpoofSession, pairing: PairingStore, vpn: LoopbackVPNController) -> Bool {
        guard CellularConnectMachine.isConnectURL(url) else { return false }
        bind(vpn: vpn, session: session, pairing: pairing)
        let stage = CellularConnectMachine.connectStage(from: url)
        if TeleportHandshakePolicy.shouldQueueCallback(handshakeInFlight: handshakeInFlight) {
            queuedConnectStages.append(stage)
            return true
        }
        if TeleportHandshakePolicy.shouldDropDuplicateCallback(
            stage: stage,
            lastStage: lastConnectStage,
            lastAt: lastConnectCallback
        ) {
            return true
        }
        lastConnectCallback = Date()
        lastConnectStage = stage
        handshakeInFlight = true
        Task {
            await drainConnectStages(startingWith: stage, session: session, pairing: pairing, vpn: vpn)
        }
        return true
    }

    /// Selecting a search result or tapping Teleport must actually run
    /// `SimulateLocation`. If the daemon is asleep, Connect / heal first.
    func teleportOrConnect(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        bind(vpn: vpn, session: session, pairing: pairing)
        guard session.pin != nil || session.simulated != nil else {
            session.lastError = "Tap the map to drop a pin first."
            return
        }
        await refreshLoopback(vpn: vpn)
        if loopbackReady {
            await applyPendingTeleport(session: session, pairing: pairing, vpn: vpn)
            return
        }
        statusMessage = "Tap Connect before teleporting. Search and map movement do not start the cellular handoff."
        session.lastError = statusMessage
        let shortcutInFlight = ConnectionJournal.load().map(ConnectionJournal.isUnfinished) ?? false
        if TeleportHandshakePolicy.shouldTeleportAfterConnectReturns(
            daemonReady: loopbackReady,
            shortcutInFlight: shortcutInFlight,
            simulationActive: session.status == .active
        ) {
            await applyPendingTeleport(session: session, pairing: pairing, vpn: vpn)
        }
    }

    func handleBecameActive(session: SpoofSession, pairing: PairingStore, vpn: LoopbackVPNController) {
        bind(vpn: vpn, session: session, pairing: pairing)
        Task {
            await refreshLoopback(vpn: vpn)
            await healIfNeeded(vpn: vpn, session: session, pairing: pairing, afterKill: false)
            // Returning from the restore Shortcut (restore_cellular / restore_vpn)
            // must not be treated as another blink, which would turn Cellular Data off again.
            if let stored = ConnectionJournal.load(), stored.phase == .awaitingRestore {
                await recoverInterruptedRestoreIfNeeded(stored, session: session, pairing: pairing, vpn: vpn)
                return
            }
            await retryStopVPNRestoreIfNeeded(vpn: vpn)
            guard ConnectionJournal.shouldSynthesizeBlinkedOnBecameActive(
                machineArmed: machine.isArmed,
                session: ConnectionJournal.load() ?? activeSession,
                live: snapshot,
                shortcutLaunchedAt: shortcutLaunchedAt
            ) else {
                return
            }
            if machine.handleReturnToApp(), !handshakeInFlight {
                handshakeInFlight = true
                await drainConnectStages(startingWith: "blinked", session: session, pairing: pairing, vpn: vpn)
            }
        }
    }

    private func handleStage(
        _ stage: String?,
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        await refreshLoopback(vpn: vpn)
        var stored = ConnectionJournal.load() ?? activeSession

        if stage == "blinked", stored?.phase == .awaitingRestore || stored?.phase == .connectingDaemon {
            return
        }

        if stage == "done" {
            await handleRestoreDone(session: session, pairing: pairing, vpn: vpn)
            return
        }

        if stage == "blinked" || stored?.phase == .awaitingBlink {
            if var stored {
                stored.phase = BootstrapStageMachine.reduce(phase: stored.phase, event: .stageBlinked)
                stored.awaitingCallbackSince = Date()
                ConnectionJournal.save(stored)
                activeSession = stored
                journalPhase = stored.phase
            }
            if stored == nil {
                // Shortcut was started by hand, so no journal exists. Empty input
                // takes the phase1 path, which drops td-home and enables LocalDevVPN.
                let synthesized = ConnectionJournal.manualBlinkSession(from: snapshot, launchID: launchID)
                ConnectionJournal.save(synthesized)
                stored = synthesized
                activeSession = synthesized
                journalPhase = synthesized.phase
            }

            let current = ConnectionJournal.load() ?? stored
            // OpenWrt needs Cellular Data (and the remote loopback path) back
            // before Locus judges or retries the developer tunnel.
            if let current, ConnectionJournal.shouldRestoreNetworkBeforeDaemonRetry(current) {
                var pending = current
                pending.pendingDaemonRetryAfterRestore = true
                pending.restoreNetworkBeforeDaemonRetry = true
                ConnectionJournal.save(pending)
                activeSession = pending
                statusMessage = "Cellular blink finished. Restoring Cellular Data before retrying the developer tunnel…"
                await runRestore(for: pending, daemonConnected: true)
                return
            }

            if current?.launchedLocalDevVPN == true {
                let localReady = await waitForLocalDevVPN(vpn: vpn)
                if !localReady {
                    if var failed = ConnectionJournal.load() ?? current {
                        failed.phase = .failed
                        failed.pendingDaemonRetryAfterRestore = false
                        ConnectionJournal.save(failed)
                        activeSession = failed
                        journalPhase = .failed
                    }
                    needsHeal = true
                    tunnelFailedBeforeRestore = true
                    statusMessage = "LocalDevVPN did not connect. Restoring Cellular Data and the previous VPN…"
                    if let failed = ConnectionJournal.load() ?? current {
                        await runRestore(for: failed, daemonConnected: false)
                    }
                    return
                }
            }
            let connected = await retryDaemon(session: session, pairing: pairing, vpn: vpn)
            // The Shortcut turned Cellular Data off for this blink. Restore it
            // (and the previous VPN when appropriate) whether the daemon came up
            // or the retry timed out — never leave the phone offline.
            if var stored = ConnectionJournal.load() ?? stored {
                if connected {
                    stored.phase = BootstrapStageMachine.reduce(phase: stored.phase, event: .daemonConnected)
                } else {
                    stored.phase = .failed
                }
                stored.pendingDaemonRetryAfterRestore = true
                ConnectionJournal.save(stored)
                activeSession = stored
                journalPhase = stored.phase
                tunnelFailedBeforeRestore = !connected
                if !connected {
                    needsHeal = true
                }
                await runRestore(for: stored, daemonConnected: connected)
            } else if !connected {
                needsHeal = true
                statusMessage = "Developer tunnel did not come up. Tap the status pill to heal."
            }
            return
        }

        _ = machine.handleConnectURL(URL(string: "locus://connect")!)
        await finishHandshake(session: session, pairing: pairing, requireArmed: false)
    }

    /// After Cellular Data / VPN is restored, wait for the live loopback path
    /// and retry the developer tunnel before surfacing a socket error.
    private func handleRestoreDone(
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        cancelWatchdog()
        let stored = ConnectionJournal.load() ?? activeSession
        let failedBlink = tunnelFailedBeforeRestore || stored?.phase == .failed
        let shouldRetry = stored?.pendingDaemonRetryAfterRestore == true && !failedBlink
        tunnelFailedBeforeRestore = false

        if failedBlink {
            clearJournal()
            needsHeal = true
            lastCellularAttemptFailed = true
            statusMessage = "Cellular Data restored, but the developer tunnel did not come up. Tap Connect to try again."
            return
        }

        await waitForLiveLoopbackPath(vpn: vpn)
        await waitForDaemon(vpn: vpn, timeout: 8)

        if shouldRetry {
            statusMessage = "Network restored. Retrying developer tunnel…"
            let connected = await retryDaemon(session: session, pairing: pairing, vpn: vpn)
            clearJournal()
            if connected {
                needsHeal = false
                await finishHandshake(session: session, pairing: pairing, requireArmed: false)
                await applyPendingTeleportIfNeeded(session: session, pairing: pairing, vpn: vpn)
            } else {
                await recoverAfterFailedDaemonRetry(session: session, pairing: pairing, vpn: vpn)
            }
            return
        }

        clearJournal()
        needsHeal = false
        await finishHandshake(session: session, pairing: pairing, requireArmed: false)
        if !loopbackReady {
            await waitForDaemon(vpn: vpn, timeout: 8)
            let connected = await retryDaemon(session: session, pairing: pairing, vpn: vpn)
            if connected {
                await applyPendingTeleportIfNeeded(session: session, pairing: pairing, vpn: vpn)
            } else {
                await recoverAfterFailedDaemonRetry(session: session, pairing: pairing, vpn: vpn)
            }
        } else {
            await applyPendingTeleportIfNeeded(session: session, pairing: pairing, vpn: vpn)
        }
    }

    /// LocalDevVPN can still be on “Connecting…” when the Shortcut returns.
    /// Wait until the *on-device* loopback tunnel is actually up. An OpenWrt
    /// route can make `loopbackPathReady` true and must not satisfy this wait.
    @discardableResult
    private func waitForLocalDevVPN(vpn: LoopbackVPNController) async -> Bool {
        statusMessage = "Waiting for LocalDevVPN to finish connecting…"
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline {
            await refreshLoopback(vpn: vpn)
            if ConnectionJournal.localLoopbackIsReady(
                localDevVPNConnected: LocalDevVPN.isConnected,
                vpnKind: snapshot.vpnKind,
                builtInConnected: vpn.builtInState.isConnected
            ) {
                return true
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return false
    }

    private func waitForLiveLoopbackPath(vpn: LoopbackVPNController, timeout: TimeInterval = 12) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            await refreshLoopback(vpn: vpn)
            if loopbackReady || loopbackPathReady {
                return
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }

    private func retryDaemon(
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async -> Bool {
        statusMessage = "Connecting developer tunnel…"
        let deadline = Date().addingTimeInterval(15)
        var delay: UInt64 = 300_000_000
        while Date() < deadline {
            await refreshLoopback(vpn: vpn)
            if loopbackReady {
                await finishHandshake(session: session, pairing: pairing, requireArmed: false)
                if handshakeSucceeded(session: session) {
                    return true
                }
            }
            try? await Task.sleep(nanoseconds: delay)
            delay = min(delay + 200_000_000, 1_000_000_000)
        }
        if loopbackReady {
            await finishHandshake(session: session, pairing: pairing, requireArmed: false)
        }
        return handshakeSucceeded(session: session)
    }

    private func handshakeSucceeded(session: SpoofSession) -> Bool {
        TeleportHandshakePolicy.daemonRetrySucceeded(
            daemonReady: loopbackReady,
            hasPendingTeleport: session.pin != nil || session.simulated != nil,
            simulationActive: session.status == .active
        )
    }

    private func runRestore(for session: BootstrapSession, daemonConnected: Bool = true) async {
        if session.launchedLocalDevVPN == true, daemonConnected {
            setPendingRemoteVPNRestore(true)
        }
        var action = ConnectionJournal.restoreActionAfterBlink(
            for: session,
            daemonConnected: daemonConnected,
            localDevVPNActive: LocalDevVPN.isConnected,
            preserveLocalDevVPNForSpoof: false
        )
        // Cellular already came back while Locus was waiting. Do not open
        // Shortcuts again just to turn Cellular Data on.
        if action == .restoreCellular, snapshot.hadCellular || snapshot.hadWiFi {
            action = .none
        }
        var stored = session
        let failed = !daemonConnected || stored.phase == .failed || tunnelFailedBeforeRestore
        stored.phase = .awaitingRestore
        stored.awaitingCallbackSince = Date()
        stored.launchID = stored.launchID ?? launchID
        stored.restoreRetryCount = 0
        ConnectionJournal.save(stored)
        journalPhase = .awaitingRestore
        activeSession = stored
        armRestoreWatchdog()
        stored.restoreShortcutInput = action == .none ? nil : action.rawValue
        ConnectionJournal.save(stored)
        switch action {
        case .restoreVPN:
            launchShortcut(input: RestoreAction.restoreVPN.rawValue)
            statusMessage = failed
                ? "Developer tunnel did not come up. Restoring Cellular Data and previous VPN…"
                : "Restoring previous VPN…"
        case .restoreCellular:
            launchShortcut(input: RestoreAction.restoreCellular.rawValue)
            statusMessage = failed
                ? "Developer tunnel did not come up. Restoring Cellular Data…"
                : "Restoring Cellular Data…"
        case .none:
            if failed {
                clearJournal()
                lastCellularAttemptFailed = true
                needsHeal = true
                statusMessage = "Developer tunnel did not come up. Tap Connect to try again."
            } else {
                clearJournal()
                needsHeal = false
                statusMessage = snapshot.badge
            }
            tunnelFailedBeforeRestore = false
        }
    }

    private func startVPNOnly(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        statusMessage = "Starting loopback VPN…"
        if vpn.mode == .builtIn {
            let started = await vpn.connectBuiltIn()
            if !started {
                if vpn.fallbackMessage != nil {
                    vpn.switchToExternalVPN()
                }
                LocalDevVPN.openOrInstall()
            }
        } else {
            LocalDevVPN.openOrInstall()
        }

        for _ in 0..<12 {
            await refreshLoopback(vpn: vpn)
            if loopbackReady { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        if loopbackReady {
            await finishHandshake(session: session, pairing: pairing, requireArmed: false)
        } else if path == .cellular {
            await runCellularShortcut(vpn: vpn, session: session, pairing: pairing)
        } else {
            statusMessage = vpn.fallbackMessage
                ?? "Loopback is not ready yet. If the VPN prompt appeared, allow it, then tap Connect again."
        }
    }

    private func runCellularShortcut(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        await refreshLoopback(vpn: vpn)
        var journal = ConnectionJournal.makeSession(from: snapshot, launchID: launchID)
        journal.phase = .awaitingBlink
        ConnectionJournal.save(journal)
        activeSession = journal
        journalPhase = .awaitingBlink

        let pending = session.pin != nil || session.simulated != nil
        machine.begin(startBuiltInVPN: false, hasPendingTeleport: pending)
        // OpenWrt already reflects 10.7.0.1. Keep that VPN; only blink Cellular
        // so remotepairingd can wake. Starting built-in / LocalDevVPN would
        // steal the single iOS VPN slot.
        let plan = CellularBlinkPlan.plan(
            vpnKind: snapshot.vpnKind,
            remoteRouteToPeer: LocalDevVPN.isRemoteVPNRouteToPeer,
            daemonReady: loopbackReady,
            keepVPNBlinkFailed: keepVPNBlinkFailed
        )
        var builtInStarted = vpn.builtInState.isConnected
        // Keep a confirmed OpenWrt loopback. For any other VPN, try the built-in
        // loopback first: starting it takes the single iOS VPN slot from WireGuard
        // so LocalDevVPN is not left stuck on Connecting.
        if plan != .keepRemoteVPN, vpn.mode == .builtIn, !vpn.builtInState.isConnected {
            builtInStarted = await vpn.connectBuiltIn()
        }
        let input = plan.shortcutInput(builtInLoopbackStarted: builtInStarted && plan == .handoffFromOtherVPN)
        journal.launchedLocalDevVPN = input == CellularConnectMachine.phase1Input
        journal.restoreNetworkBeforeDaemonRetry = input == CellularConnectMachine.phase1KeepVPNInput
        journal.awaitingCallbackSince = Date()
        ConnectionJournal.save(journal)
        activeSession = journal
        launchShortcut(input: input)
        armBlinkWatchdog()
        switch plan {
        case .keepRemoteVPN:
            statusMessage = "Running \(shortcutName) (keeping OpenWrt VPN). Locus restores Cellular Data when the Shortcut returns, then retries the daemon."
        case .handoffFromOtherVPN:
            statusMessage = builtInStarted
                ? "Running \(shortcutName) (handed off from the previous VPN to the built-in loopback). Locus retries the daemon when the Shortcut returns."
                : "Running \(shortcutName) (handing off from the previous VPN to LocalDevVPN). Locus retries the daemon when the Shortcut returns."
        case .blinkAndEnableLocalDevVPN:
            statusMessage = "Running \(shortcutName). Locus retries the daemon when the Shortcut returns."
        }
    }

    private func finishHandshake(
        session: SpoofSession,
        pairing: PairingStore,
        requireArmed: Bool
    ) async {
        if requireArmed, machine.phase != .handshaking, machine.phase != .armed {
            return
        }
        if machine.phase == .armed {
            _ = machine.handleReturnToApp()
        } else if machine.phase == .idle {
            machine.phase = .handshaking
        }

        statusMessage = "Establishing developer tunnel…"

        if !pairing.hasPairingFile {
            machine.handshakeFailed("Import an RPPairing file in Settings first.")
            statusMessage = "Import an RPPairing file in Settings first."
            session.lastError = statusMessage
            return
        }

        if let coordinate = session.simulated ?? session.pin {
            guard TeleportHandshakePolicy.shouldAttemptTeleport(daemonReady: loopbackReady) else {
                machine.handshakeFailed("Loopback path is up, but remotepairingd is not listening. On cellular, tap Connect to blink Cellular Data.")
                statusMessage = "Loopback path is up, but remotepairingd is not listening. On cellular, tap Connect to blink Cellular Data."
                return
            }
            session.teleport(to: coordinate, pairing: pairing)
            if session.status == .active {
                machine.handshakeSucceeded()
                loopbackReady = true
                needsHeal = false
                statusMessage = snapshot.badge
            } else {
                let message = session.lastError ?? "Could not open the developer tunnel."
                machine.handshakeFailed(message)
                statusMessage = message
                needsHeal = true
            }
            return
        }

        if loopbackReady {
            machine.handshakeSucceeded()
            statusMessage = "Developer tunnel ready. Drop a pin and teleport."
        } else if loopbackPathReady {
            machine.handshakeFailed("Loopback path is up, but remotepairingd is not listening. On cellular, tap Connect to blink Cellular Data.")
            statusMessage = "Loopback path is up, but remotepairingd is not listening. On cellular, tap Connect to blink Cellular Data."
        } else {
            machine.handshakeFailed("Loopback tunnel is not connected.")
            statusMessage = "Loopback tunnel is not connected."
        }
    }

    private func drainConnectStages(
        startingWith stage: String?,
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        var next: String?? = .some(stage)
        while let current = next {
            await handleStage(current, session: session, pairing: pairing, vpn: vpn)
            if queuedConnectStages.isEmpty {
                next = nil
            } else {
                next = .some(queuedConnectStages.removeFirst())
            }
        }
        handshakeInFlight = false
    }

    private func waitForDaemon(vpn: LoopbackVPNController, timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            await refreshLoopback(vpn: vpn)
            if loopbackReady { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }

    private func applyPendingTeleportIfNeeded(
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        guard session.pin != nil || session.simulated != nil else { return }
        guard session.status != .active else { return }
        await applyPendingTeleport(session: session, pairing: pairing, vpn: vpn)
    }

    private func applyPendingTeleport(
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        guard let coordinate = session.simulated ?? session.pin else { return }
        await refreshLoopback(vpn: vpn)
        if !loopbackReady {
            await waitForDaemon(vpn: vpn, timeout: 8)
        }
        guard TeleportHandshakePolicy.shouldAttemptTeleport(daemonReady: loopbackReady) else {
            statusMessage = "remotepairingd is still asleep. Connect must wake the developer tunnel before teleporting."
            return
        }
        session.teleport(to: coordinate, pairing: pairing)
        if session.status == .active {
            needsHeal = false
            machine.handshakeSucceeded()
            statusMessage = snapshot.badge
            return
        }
        let message = session.lastError ?? "Could not open the developer tunnel."
        statusMessage = message
        needsHeal = true
        machine.handshakeFailed(message)
        finishFailedCellularAttempt(message)
    }

    private func recoverAfterFailedDaemonRetry(
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        needsHeal = true
        machine.handshakeFailed(session.lastError ?? "Developer tunnel did not come up.")
        keepVPNBlinkFailed = true
        let message = session.lastError
            ?? "Cellular Data restored, but the developer tunnel did not come up. Tap Connect to try again."
        finishFailedCellularAttempt(message)
        if session.pin != nil || session.simulated != nil {
            session.lastError = message
        }
    }

    /// Stop the handoff overlay and refuse automatic `phase1` until the user taps Connect.
    private func finishFailedCellularAttempt(_ message: String) {
        lastCellularAttemptFailed = true
        clearJournal()
        needsHeal = true
        statusMessage = message
    }

    /// After Stop, put `td-home` back if this session kept LocalDevVPN so the
    /// developer tunnel would stay alive while spoofing.
    func restoreRemoteVPNAfterStop() {
        guard pendingRemoteVPNRestore else { return }
        stopRestoreLaunchedAt = Date()
        stopRestoreRetried = false
        launchShortcut(input: RestoreAction.restoreVPN.rawValue)
        statusMessage = "Restoring previous VPN…"
    }

    private func setPendingRemoteVPNRestore(_ pending: Bool) {
        pendingRemoteVPNRestore = pending
        UserDefaults.standard.set(pending, forKey: Self.pendingRemoteVPNRestoreKey)
    }

    /// The restore Shortcut stopped before `locus://connect?stage=done`, for example
    /// because `Connect to VPN` failed with `NEVPNErrorDomain error 2` while
    /// LocalDevVPN was still releasing the VPN slot. When Locus is foreground again,
    /// re-run the restore if Cellular Data is still off or the previous WireGuard
    /// profile never came back; otherwise finish from the live network so the user
    /// is not left waiting. Works with the already-imported Shortcut.
    private func recoverInterruptedRestoreIfNeeded(
        _ stored: BootstrapSession,
        session: SpoofSession,
        pairing: PairingStore,
        vpn: LoopbackVPNController
    ) async {
        guard !handshakeInFlight, !healInFlight else { return }
        await refreshLoopback(vpn: vpn)
        guard let current = ConnectionJournal.load(), current.phase == .awaitingRestore, current.id == stored.id else { return }
        switch ConnectionJournal.foregroundRestoreAction(session: current, live: snapshot) {
        case .none:
            return
        case .restoreNetwork, .finishLocally, .treatAsBlinked, .retryDaemon:
            // Do not relaunch the Shortcut from a foreground return. If the
            // network is already back, finish. If Cellular Data is still off,
            // restore it once and stop.
            if ConnectionJournal.cellularIsOff(snapshot) {
                await runRestore(for: current, daemonConnected: false)
            } else {
                statusMessage = "Restore finished from the live network."
                handshakeInFlight = true
                await handleRestoreDone(session: session, pairing: pairing, vpn: vpn)
                handshakeInFlight = false
            }
        }
    }

    /// After Stop, `restore_vpn` can fail the same way. Retry it once if `td-home`
    /// is still down when Locus comes back to the foreground.
    private func retryStopVPNRestoreIfNeeded(vpn: LoopbackVPNController) async {
        guard let launched = stopRestoreLaunchedAt else { return }
        await refreshLoopback(vpn: vpn)
        if snapshot.vpnKind == .remoteLoopback || snapshot.vpnKind == .vpnNoLoopback {
            stopRestoreLaunchedAt = nil
            setPendingRemoteVPNRestore(false)
            return
        }
        guard Date().timeIntervalSince(launched) >= ConnectionJournal.restoreForegroundGrace else { return }
        // A missed Stop restore is left for the user. Foregrounding must not
        // open Shortcuts again.
        stopRestoreLaunchedAt = nil
        _ = vpn
    }

    @discardableResult
    private func runWatchdogIfNeeded(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async -> Bool {
        guard let stored = ConnectionJournal.load(), ConnectionJournal.isUnfinished(stored) else {
            return false
        }
        let action = ConnectionJournal.watchdogAction(session: stored, live: snapshot)
        switch action {
        case .none:
            return false
        case .treatAsBlinked:
            statusMessage = "Shortcut callback timed out. Checking the cellular blink…"
            await handleStage("blinked", session: session, pairing: pairing, vpn: vpn)
            return true
        case .restoreNetwork:
            needsHeal = true
            statusMessage = "Shortcut callback timed out. Restoring Cellular Data…"
            await runRestore(for: stored, daemonConnected: false)
            return true
        case .finishLocally:
            statusMessage = "Shortcut callback timed out. Finishing from the live network…"
            await handleRestoreDone(session: session, pairing: pairing, vpn: vpn)
            return true
        case .retryDaemon:
            statusMessage = "Network is back. Checking the developer tunnel…"
            let connected = await retryDaemon(session: session, pairing: pairing, vpn: vpn)
            if connected {
                clearJournal()
                needsHeal = false
            } else {
                tunnelFailedBeforeRestore = true
                needsHeal = true
                await runRestore(for: stored, daemonConnected: false)
            }
            return true
        }
    }

    private func armBlinkWatchdog() {
        armWatchdog(after: ConnectionJournal.blinkCallbackTimeout)
    }

    private func armRestoreWatchdog() {
        armWatchdog(after: ConnectionJournal.restoreCallbackTimeout)
    }

    private func armWatchdog(after delay: TimeInterval) {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            let nanos = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            await self?.fireWatchdog()
        }
    }

    private func fireWatchdog() async {
        guard let vpn = boundVPN, let session = boundSession, let pairing = boundPairing else { return }
        await refreshLoopback(vpn: vpn)
        _ = await runWatchdogIfNeeded(vpn: vpn, session: session, pairing: pairing)
    }

    private func bind(vpn: LoopbackVPNController, session: SpoofSession, pairing: PairingStore) {
        boundVPN = vpn
        boundSession = session
        boundPairing = pairing
    }

    private func cancelWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = nil
    }

    private func clearJournal() {
        cancelWatchdog()
        ConnectionJournal.clear()
        activeSession = nil
        journalPhase = .idle
    }

    private func launchShortcut(input: String?) {
        guard let url = CellularConnectMachine.shortcutRunURL(name: shortcutName, input: input) else { return }
        shortcutLaunchedAt = Date()
        UIApplication.shared.open(url)
    }
}
