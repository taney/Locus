import Foundation

enum BootstrapPhase: String, Codable, Equatable, Sendable {
    case idle
    case awaitingBlink
    case connectingDaemon
    case awaitingRestore
    case failed
}

struct BootstrapSession: Codable, Equatable, Sendable {
    var id: UUID
    var startedAt: Date
    var phase: BootstrapPhase
    var initialSnapshot: NetworkSnapshot
    /// True when this blink asked the Shortcut for `phase1`, which opens LocalDevVPN.
    var launchedLocalDevVPN: Bool? = nil
    /// Process that created this session. A mismatch on launch means Locus was killed.
    var launchID: UUID? = nil
    /// OpenWrt / keep-VPN blink: restore Cellular Data before judging the daemon.
    var restoreNetworkBeforeDaemonRetry: Bool? = nil
    /// When Locus started waiting for the current Shortcut callback.
    var awaitingCallbackSince: Date? = nil
    /// After `restore_cellular` / `restore_vpn`, retry the developer tunnel on `stage=done`.
    var pendingDaemonRetryAfterRestore: Bool? = nil
    /// Shortcut input (`restore_cellular` / `restore_vpn`) Locus launched for this restore.
    var restoreShortcutInput: String? = nil
    /// How many times Locus re-ran the restore Shortcut because `stage=done` never arrived.
    var restoreRetryCount: Int? = nil
    /// Location was already injected. `stage=done` must keep that spoof and not retry the daemon.
    var locationSetBeforeRestore: Bool? = nil
}

enum RestoreAction: String, Equatable, Sendable {
    case restoreVPN = "restore_vpn"
    case restoreCellular = "restore_cellular"
    case none
}

enum JournalLaunchAction: Equatable, Sendable {
    case none
    case clear
    case restoreNetwork
}

enum CallbackWatchdogAction: Equatable, Sendable {
    case none
    case treatAsBlinked
    case restoreNetwork
    case finishLocally
    case retryDaemon
}

enum ProcessLaunch {
    static let currentID = UUID()
    static let defaultsKey = "locus.processLaunchID"

    @discardableResult
    static func rotate(defaults: UserDefaults = .standard) -> UUID {
        defaults.set(currentID.uuidString, forKey: defaultsKey)
        return currentID
    }

    static func storedID(defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: defaultsKey).flatMap(UUID.init(uuidString:))
    }
}

enum ConnectionJournal {
    static let defaultsKey = "locus.bootstrapSession"
    static let stallTimeout: TimeInterval = 25
    static let staleTimeout: TimeInterval = 90
    /// `phase1` waits 2s for LocalDevVPN; keep slack for Shortcuts hops and VPN switching.
    static let blinkCallbackTimeout: TimeInterval = 28
    /// `restore_vpn` waits 2s after disabling LocalDevVPN, then reconnects WireGuard.
    /// Older imported Shortcuts may wait longer, so the timeout still covers those.
    static let restoreCallbackTimeout: TimeInterval = 22
    /// Foreground return during `awaitingRestore` waits this long before deciding the
    /// restore Shortcut stopped (for example `NEVPNErrorDomain error 2`).
    static let restoreForegroundGrace: TimeInterval = 14

    static func load(defaults: UserDefaults = .standard) -> BootstrapSession? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(BootstrapSession.self, from: data)
    }

    static func save(_ session: BootstrapSession, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    static func makeSession(
        from snapshot: NetworkSnapshot,
        now: Date = Date(),
        launchID: UUID = ProcessLaunch.currentID
    ) -> BootstrapSession {
        var initial = snapshot
        initial.shouldRestorePreviousVPN = shouldRestorePreviousVPN(snapshot)
        return BootstrapSession(
            id: UUID(),
            startedAt: now,
            phase: .awaitingBlink,
            initialSnapshot: initial,
            launchID: launchID,
            awaitingCallbackSince: now
        )
    }

    /// Revert to the previous VPN only when one was already providing loopback
    /// (or the user asked to restore a remote VPN). If nothing was up, keep
    /// LocalDevVPN and only restore Cellular Data.
    static func shouldRestorePreviousVPN(_ snapshot: NetworkSnapshot) -> Bool {
        snapshot.vpnKind == .remoteLoopback
            || (snapshot.vpnKind == .vpnNoLoopback && snapshot.shouldRestorePreviousVPN)
    }

    /// A remote WireGuard tunnel was up before this blink, even if the loopback
    /// probe had not confirmed it (`Cellular • VPN`).
    static func remoteVPNWasUp(_ snapshot: NetworkSnapshot) -> Bool {
        snapshot.vpnKind == .remoteLoopback || snapshot.vpnKind == .vpnNoLoopback
    }

    /// Keep-VPN / OpenWrt blinks must not retry the developer tunnel until
    /// Cellular Data is back and the remote loopback path can recover.
    static func shouldRestoreNetworkBeforeDaemonRetry(_ session: BootstrapSession) -> Bool {
        if session.restoreNetworkBeforeDaemonRetry == true { return true }
        if session.launchedLocalDevVPN == true { return false }
        return remoteVPNWasUp(session.initialSnapshot)
    }

    static func restoreAction(for snapshot: NetworkSnapshot) -> RestoreAction {
        restoreAction(for: snapshot, afterCellularBlink: false)
    }

    /// Snapshot-only restore. Never selects `restore_vpn` here: that Shortcut
    /// branch always opens `localdevvpn://disable`, which must not run unless
    /// this session started LocalDevVPN or LocalDevVPN is currently active.
    static func restoreAction(for snapshot: NetworkSnapshot, afterCellularBlink: Bool) -> RestoreAction {
        if snapshot.hadCellular {
            return .restoreCellular
        }
        if afterCellularBlink && !snapshot.hadWiFi {
            return .restoreCellular
        }
        return .none
    }

    /// Restore to run once the daemon retry finishes, whether it connected or timed out.
    /// A failed blink must still turn Cellular Data back on.
    ///
    /// LocalDevVPN stays up only long enough to inject the location. After that,
    /// `restore_vpn` disconnects it and puts `td-home` back. `locationd` keeps
    /// the simulated coordinate after the developer tunnel closes.
    static func restoreActionAfterBlink(
        for session: BootstrapSession,
        daemonConnected: Bool,
        locationSet: Bool = false
    ) -> RestoreAction {
        if session.launchedLocalDevVPN == true {
            if !daemonConnected || locationSet {
                return .restoreVPN
            }
            return .restoreCellular
        }
        return restoreAction(for: session.initialSnapshot, afterCellularBlink: true)
    }

    /// After a successful teleport, put `td-home` back if this session used LocalDevVPN.
    static func shouldRestoreRemoteVPNAfterLocation(
        launchedLocalDevVPN: Bool,
        simulationActive: Bool
    ) -> Bool {
        simulationActive && launchedLocalDevVPN
    }

    /// A Shortcuts / widget launch has no journal. Empty Shortcut Input takes the
    /// `phase1` path, so the follow-up restore must be `restore_vpn`.
    static func manualBlinkSession(
        from live: NetworkSnapshot,
        now: Date = Date(),
        launchID: UUID = ProcessLaunch.currentID
    ) -> BootstrapSession {
        var synthesized = makeSession(from: live, now: now, launchID: launchID)
        synthesized.phase = .connectingDaemon
        synthesized.launchedLocalDevVPN = true
        synthesized.restoreNetworkBeforeDaemonRetry = false
        synthesized.initialSnapshot.shouldRestorePreviousVPN = true
        return synthesized
    }

    static func isUnfinished(_ session: BootstrapSession) -> Bool {
        session.phase != .idle
    }

    static func networkIsUp(_ live: NetworkSnapshot) -> Bool {
        live.hadWiFi || live.hadCellular
    }

    static func cellularIsOff(_ live: NetworkSnapshot) -> Bool {
        !live.hadCellular && !live.hadWiFi
    }

    /// After a kill, or after 25s stalled in blink/daemon, turn Cellular back on
    /// if it was on and is currently off with Wi-Fi also off.
    static func shouldAutoHeal(
        session: BootstrapSession,
        live: NetworkSnapshot,
        now: Date = Date(),
        afterKill: Bool
    ) -> Bool {
        guard isUnfinished(session) else { return false }
        // The journal only exists after a cellular blink, so a stale `hadCellular`
        // must not stop the heal from turning Cellular Data back on.
        guard session.initialSnapshot.hadCellular || !session.initialSnapshot.hadWiFi else { return false }
        guard cellularIsOff(live) else { return false }
        let age = now.timeIntervalSince(session.startedAt)
        let stalled = session.phase == .awaitingBlink || session.phase == .connectingDaemon
            || session.phase == .failed || session.phase == .awaitingRestore
        return afterKill || (stalled && age > stallTimeout)
    }

    static func shouldClearStale(
        session: BootstrapSession,
        live: NetworkSnapshot,
        now: Date = Date()
    ) -> Bool {
        guard isUnfinished(session) else { return false }
        let age = now.timeIntervalSince(session.startedAt)
        return age > staleTimeout && networkIsUp(live)
    }

    /// Cold launch / force-kill: reconcile immediately against live radios.
    /// Do not wait 25s–90s, and do not block Connect while Cellular/Wi-Fi is already up.
    static func reconcileOnLaunch(
        session: BootstrapSession?,
        live: NetworkSnapshot,
        currentLaunchID: UUID = ProcessLaunch.currentID
    ) -> JournalLaunchAction {
        guard let session, isUnfinished(session) else { return .none }
        if session.launchID == currentLaunchID {
            return .none
        }
        if networkIsUp(live) {
            return .clear
        }
        return .restoreNetwork
    }

    /// Returning to Locus must not invent `blinked` while Shortcuts is still running.
    /// A real `locus://connect?stage=blinked` callback is accepted separately.
    static func shouldSynthesizeBlinkedOnBecameActive(
        machineArmed: Bool,
        session: BootstrapSession?,
        live: NetworkSnapshot,
        shortcutLaunchedAt: Date?,
        now: Date = Date(),
        minimumBlinkElapsed: TimeInterval = 2.0
    ) -> Bool {
        guard machineArmed else { return false }
        guard let session, session.phase == .awaitingBlink else { return false }
        if let shortcutLaunchedAt, now.timeIntervalSince(shortcutLaunchedAt) < minimumBlinkElapsed {
            return false
        }
        // Cellular-only blink turns Cellular Data off. If Cellular or Wi-Fi is
        // still up, the Shortcut has not finished the blink yet.
        return cellularIsOff(live)
    }

    static func watchdogAction(
        session: BootstrapSession,
        live: NetworkSnapshot,
        now: Date = Date()
    ) -> CallbackWatchdogAction {
        guard isUnfinished(session) else { return .none }
        let started = session.awaitingCallbackSince ?? session.startedAt
        let age = now.timeIntervalSince(started)
        switch session.phase {
        case .awaitingBlink:
            guard age >= blinkCallbackTimeout else { return .none }
            if cellularIsOff(live) {
                return .treatAsBlinked
            }
            if networkIsUp(live) {
                return shouldRestoreNetworkBeforeDaemonRetry(session) ? .retryDaemon : .finishLocally
            }
            return .restoreNetwork
        case .awaitingRestore:
            guard age >= restoreCallbackTimeout else { return .none }
            if networkIsUp(live) {
                return .finishLocally
            }
            return .restoreNetwork
        case .connectingDaemon:
            guard age >= stallTimeout else { return .none }
            if cellularIsOff(live) {
                return .restoreNetwork
            }
            return .retryDaemon
        case .failed:
            if cellularIsOff(live) {
                return .restoreNetwork
            }
            return .none
        case .idle:
            return .none
        }
    }

    /// Returning to Locus while a restore Shortcut should still be running must not
    /// be mistaken for a failed restore. Once the grace period passes without
    /// `stage=done`, either re-run the restore (Cellular still off, or the previous
    /// WireGuard profile never came back) or finish from the live network.
    static func foregroundRestoreAction(
        session: BootstrapSession,
        live: NetworkSnapshot,
        now: Date = Date()
    ) -> CallbackWatchdogAction {
        guard session.phase == .awaitingRestore else { return .none }
        let started = session.awaitingCallbackSince ?? session.startedAt
        guard now.timeIntervalSince(started) >= restoreForegroundGrace else { return .none }
        let retries = session.restoreRetryCount ?? 0
        if cellularIsOff(live) {
            return retries < 2 ? .restoreNetwork : .none
        }
        guard networkIsUp(live) else { return .none }
        if session.restoreShortcutInput == RestoreAction.restoreVPN.rawValue,
           live.vpnKind != .remoteLoopback,
           live.vpnKind != .vpnNoLoopback,
           retries < 1 {
            return .restoreNetwork
        }
        return .finishLocally
    }

    /// LocalDevVPN wait must ignore a generic loopback path that OpenWrt can satisfy.
    static func localLoopbackIsReady(
        localDevVPNConnected: Bool,
        vpnKind: VPNKind,
        builtInConnected: Bool
    ) -> Bool {
        localDevVPNConnected || vpnKind == .localLoopback || builtInConnected
    }
}

/// Pure stage machine for the event-driven Shortcut callbacks.
enum BootstrapStageMachine {
    enum Event: Equatable {
        case startBlink
        case stageBlinked
        case daemonConnected
        case stageDone
        case fail
    }

    static func reduce(phase: BootstrapPhase, event: Event) -> BootstrapPhase {
        switch (phase, event) {
        case (_, .fail):
            return .failed
        case (.idle, .startBlink), (.failed, .startBlink):
            return .awaitingBlink
        case (.awaitingBlink, .stageBlinked), (.idle, .stageBlinked):
            return .connectingDaemon
        case (.connectingDaemon, .daemonConnected):
            return .awaitingRestore
        case (.awaitingRestore, .stageDone), (.connectingDaemon, .stageDone):
            return .idle
        default:
            return phase
        }
    }
}

/// A failed cellular blink must not start `phase1` again by itself.
/// Foreground, auto-connect, and network callbacks can only continue an
/// in-flight Shortcut. The user taps Connect to try again.
enum CellularConnectRetryPolicy {
    static func shouldAutoStartPhase1(
        userInitiated: Bool,
        lastAttemptFailed: Bool
    ) -> Bool {
        if userInitiated { return true }
        return !lastAttemptFailed
    }

    static func handoffOverlayVisible(
        phase: BootstrapPhase,
        cellularOff: Bool,
        networkUp: Bool
    ) -> Bool {
        // The placeholder exists only while the phone has no usable network.
        // As soon as Cellular Data or Wi-Fi is reachable, or the journal is
        // idle/failed, the map must come back even if `stage=done` is late.
        if networkUp || !cellularOff {
            return false
        }
        switch phase {
        case .awaitingBlink, .connectingDaemon, .awaitingRestore:
            return true
        case .failed, .idle:
            return false
        }
    }
}

/// Rules for treating Connect / Teleport as successful.
/// An OpenWrt path (TCP RST) is not daemon-ready, and a dropped pin is not a
/// system-wide spoof until `SimulateLocation` actually succeeds.
enum TeleportHandshakePolicy {
    static func daemonRetrySucceeded(
        daemonReady: Bool,
        hasPendingTeleport: Bool,
        simulationActive: Bool
    ) -> Bool {
        guard daemonReady else { return false }
        if hasPendingTeleport { return simulationActive }
        return true
    }

    /// Never call `SimulateLocation` while `remotepairingd` is asleep.
    static func shouldAttemptTeleport(daemonReady: Bool) -> Bool {
        daemonReady
    }

    /// After Connect returns, a pending pin must wait for the Shortcut / daemon.
    /// Teleporting immediately produces `device socket io failed` and skips the blink.
    static func shouldTeleportAfterConnectReturns(
        daemonReady: Bool,
        shortcutInFlight: Bool,
        simulationActive: Bool
    ) -> Bool {
        daemonReady && !shortcutInFlight && !simulationActive
    }

    /// Drop only an identical duplicate callback. A `stage=done` that arrives
    /// within a second of `stage=blinked` must still be handled: OpenWrt
    /// `restore_cellular` can return that quickly.
    static func shouldDropDuplicateCallback(
        stage: String?,
        lastStage: String?,
        lastAt: Date?,
        now: Date = Date(),
        window: TimeInterval = 1.0
    ) -> Bool {
        guard let lastAt, now.timeIntervalSince(lastAt) < window else { return false }
        return lastStage == stage
    }

    static func shouldQueueCallback(handshakeInFlight: Bool) -> Bool {
        handshakeInFlight
    }

    static func statusLabel(
        isConnecting: Bool,
        needsHeal: Bool,
        daemonReady: Bool,
        pathReady: Bool,
        badge: String,
        failureMessage: String? = nil
    ) -> String {
        if isConnecting { return "Connecting…" }
        if needsHeal {
            if let failureMessage, !failureMessage.isEmpty {
                return failureMessage
            }
            return "Needs Heal"
        }
        if pathReady && !daemonReady {
            return "\(badge) · daemon asleep"
        }
        return badge
    }
}

/// Which Shortcut input starts a cellular blink, based on the VPN that was up.
enum CellularBlinkPlan: String, Equatable, Sendable {
    /// OpenWrt WireGuard already reflects `10.7.0.1`. Keep it; only blink Cellular Data.
    case keepRemoteVPN
    /// A regular VPN (WireGuard without loopback) holds the single iOS VPN slot.
    /// Start the built-in loopback first so it takes the slot, then blink and let
    /// the Shortcut hand off to LocalDevVPN only if the built-in tunnel could not start.
    case handoffFromOtherVPN
    /// No VPN, or LocalDevVPN already up: blink and enable LocalDevVPN.
    case blinkAndEnableLocalDevVPN

    var shortcutInput: String {
        switch self {
        case .keepRemoteVPN:
            return CellularConnectMachine.phase1KeepVPNInput
        case .handoffFromOtherVPN, .blinkAndEnableLocalDevVPN:
            return CellularConnectMachine.phase1Input
        }
    }

    /// Input to launch after trying the built-in loopback for a `.handoffFromOtherVPN`.
    /// If the built-in tunnel took the slot, do not also open LocalDevVPN over it.
    func shortcutInput(builtInLoopbackStarted: Bool) -> String {
        if self == .handoffFromOtherVPN && builtInLoopbackStarted {
            return CellularConnectMachine.phase1KeepVPNInput
        }
        return shortcutInput
    }

    static func plan(
        vpnKind: VPNKind,
        remoteRouteToPeer: Bool,
        daemonReady: Bool = false,
        keepVPNBlinkFailed: Bool = false
    ) -> CellularBlinkPlan {
        // Keeping OpenWrt (`phase1_keep_vpn`) does not wake `remotepairingd` on
        // 5G. If the daemon is asleep, or a keep-VPN blink already failed,
        // escalate to `phase1` so LocalDevVPN takes the slot and wakes it.
        if !daemonReady || keepVPNBlinkFailed {
            return .blinkAndEnableLocalDevVPN
        }
        if vpnKind == .remoteLoopback {
            return .keepRemoteVPN
        }
        if vpnKind == .vpnNoLoopback {
            return .keepRemoteVPN
        }
        if vpnKind == .none && remoteRouteToPeer {
            return .keepRemoteVPN
        }
        return .blinkAndEnableLocalDevVPN
    }
}
