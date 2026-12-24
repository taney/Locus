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

    static func restoreAction(for snapshot: NetworkSnapshot) -> RestoreAction {
        if shouldRestorePreviousVPN(snapshot) {
            return .restoreVPN
        }
        if snapshot.hadCellular {
            return .restoreCellular
        }
        return .none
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
        guard session.initialSnapshot.hadCellular else { return false }
        guard !live.hadCellular, !live.hadWiFi else { return false }
        let age = now.timeIntervalSince(session.startedAt)
        let stalled = session.phase == .awaitingBlink || session.phase == .connectingDaemon || session.phase == .failed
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
