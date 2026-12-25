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
    var launchedLocalDevVPN: Bool?
}

enum RestoreAction: String, Equatable, Sendable {
    case restoreVPN = "restore_vpn"
    case restoreCellular = "restore_cellular"
    case none
}

enum ConnectionJournal {
    static let defaultsKey = "locus.bootstrapSession"
    static let stallTimeout: TimeInterval = 25
    static let staleTimeout: TimeInterval = 90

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

    static func makeSession(from snapshot: NetworkSnapshot, now: Date = Date()) -> BootstrapSession {
        var initial = snapshot
        initial.shouldRestorePreviousVPN = shouldRestorePreviousVPN(snapshot)
        return BootstrapSession(
            id: UUID(),
            startedAt: now,
            phase: .awaitingBlink,
            initialSnapshot: initial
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

    static func restoreAction(for snapshot: NetworkSnapshot) -> RestoreAction {
        restoreAction(for: snapshot, afterCellularBlink: false)
    }

    /// Every journal session is created by `runCellularShortcut`, so the Shortcut
    /// turned Cellular Data off. `hadCellular` can be stale (WireGuard can hide the
    /// `pdp_ip` address, or the path can read as `.other`), so after a blink never
    /// return `.none` while Wi‑Fi is off — always turn Cellular Data back on.
    static func restoreAction(for snapshot: NetworkSnapshot, afterCellularBlink: Bool) -> RestoreAction {
        if shouldRestorePreviousVPN(snapshot) {
            return .restoreVPN
        }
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
    static func restoreActionAfterBlink(for session: BootstrapSession, daemonConnected: Bool) -> RestoreAction {
        _ = daemonConnected
        // LocalDevVPN takes the single iOS VPN slot and disables the previous
        // WireGuard profile. If a remote VPN was up, put it back even when the
        // Restore Previous VPN toggle is off.
        if session.launchedLocalDevVPN == true, remoteVPNWasUp(session.initialSnapshot) {
            return .restoreVPN
        }
        return restoreAction(for: session.initialSnapshot, afterCellularBlink: true)
    }

    static func isUnfinished(_ session: BootstrapSession) -> Bool {
        session.phase != .idle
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
        guard !live.hadCellular, !live.hadWiFi else { return false }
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
        let healthy = live.hadWiFi || live.hadCellular || live.loopbackReachable
        return age > staleTimeout && healthy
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

    static func plan(vpnKind: VPNKind, remoteRouteToPeer: Bool) -> CellularBlinkPlan {
        // Only a confirmed remote loopback path (probe reached the phone) keeps the VPN.
        // A remote route whose probe failed is `.vpnNoLoopback`; keeping that VPN and
        // never starting a loopback leaves the daemon unreachable.
        if vpnKind == .remoteLoopback {
            return .keepRemoteVPN
        }
        // `Cellular • VPN` is a remote utun whose loopback probe has not succeeded
        // yet. That is still td-home / OpenWrt after a blink. Do not hand the slot
        // to LocalDevVPN: enabling it disables the WireGuard profile, and the later
        // Connect to VPN then fails with NEVPNErrorDomain error 2.
        if vpnKind == .vpnNoLoopback {
            return .keepRemoteVPN
        }
        if vpnKind == .none && remoteRouteToPeer {
            // Route exists but no utun address was classified; treat as remote path.
            return .keepRemoteVPN
        }
        return .blinkAndEnableLocalDevVPN
    }
}
