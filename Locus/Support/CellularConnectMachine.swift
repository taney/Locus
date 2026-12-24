import Foundation

enum CellularConnectPhase: Equatable, Sendable {
    case idle
    case startingVPN
    case armed
    case handshaking
    case succeeded
    case failed(String)

    var isArmed: Bool {
        switch self {
        case .armed, .handshaking: return true
        default: return false
        }
    }
}

/// Cellular Data blink workflow. iOS has no public API to toggle Cellular Data,
/// so Locus arms a handshake, opens the user's Shortcut, and finishes DVT when
/// the Shortcut returns via `locus://connect` or `scenePhase == .active`.
struct CellularConnectMachine: Equatable, Sendable {
    static let defaultShortcutName = "Locus Cellular Connect"
    static let phase1Input = "phase1"
    static let phase1KeepVPNInput = "phase1_keep_vpn"
    static let shortcutNameKey = "locus.cellularShortcutName"
    static let connectHost = "connect"
    static let urlScheme = "locus"

    var phase: CellularConnectPhase = .idle
    var shortcutName: String = defaultShortcutName
    var pendingTeleport: Bool = false

    var isArmed: Bool { phase.isArmed }

    static func storedShortcutName(defaults: UserDefaults = .standard) -> String {
        let stored = defaults.string(forKey: shortcutNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let stored, !stored.isEmpty { return stored }
        return defaultShortcutName
    }

    static func setShortcutName(_ name: String, defaults: UserDefaults = .standard) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(trimmed.isEmpty ? defaultShortcutName : trimmed, forKey: shortcutNameKey)
    }

    static func shortcutRunURL(name: String, input: String? = nil) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = trimmed.isEmpty ? defaultShortcutName : trimmed
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        var items = [URLQueryItem(name: "name", value: resolved)]
        if let input, !input.isEmpty {
            items.append(URLQueryItem(name: "input", value: "text"))
            items.append(URLQueryItem(name: "text", value: input))
        }
        components.queryItems = items
        return components.url
    }

    static func connectStage(from url: URL) -> String? {
        guard isConnectURL(url) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "stage" })?
            .value?
            .lowercased()
    }

    static let shortcutsAppURL = URL(string: "shortcuts://")!

    static func isConnectURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == urlScheme else { return false }
        let host = (url.host ?? "").lowercased()
        if host == connectHost { return true }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return host.isEmpty && path == connectHost
    }

    mutating func begin(startBuiltInVPN: Bool, hasPendingTeleport: Bool) {
        pendingTeleport = hasPendingTeleport
        phase = startBuiltInVPN ? .startingVPN : .armed
    }

    mutating func vpnReady() {
        guard phase == .startingVPN else { return }
        phase = .armed
    }

    mutating func vpnFailed(_ message: String) {
        phase = .failed(message)
    }

    /// Shortcut returned, or the app became active while armed.
    @discardableResult
    mutating func handleReturnToApp() -> Bool {
        guard phase == .armed else { return false }
        phase = .handshaking
        return true
    }

    @discardableResult
    mutating func handleConnectURL(_ url: URL) -> Bool {
        guard Self.isConnectURL(url) else { return false }
        if phase == .idle {
            // Cold open of locus://connect still attempts the handshake.
            phase = .handshaking
            return true
        }
        if phase == .handshaking || phase == .succeeded {
            return true
        }
        return handleReturnToApp() || phase == .handshaking
    }

    mutating func handshakeSucceeded() {
        phase = .succeeded
        pendingTeleport = false
    }

    mutating func handshakeFailed(_ message: String) {
        phase = .failed(message)
    }

    mutating func reset() {
        phase = .idle
        pendingTeleport = false
    }
}
