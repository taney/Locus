import Foundation

enum VPNMode: String, CaseIterable, Identifiable, Sendable {
    case builtIn
    case external

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn: return "Built-in Loopback VPN"
        case .external: return "External VPN (LocalDevVPN / AmneziaWG)"
        }
    }

    var shortTitle: String {
        switch self {
        case .builtIn: return "Built-in"
        case .external: return "External"
        }
    }
}

enum VPNConnectionState: String, Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case disconnecting
    case unavailable
    case failed

    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .disconnecting: return "Disconnecting…"
        case .unavailable: return "Unavailable"
        case .failed: return "Failed"
        }
    }

    var isConnected: Bool { self == .connected }
}

/// Pure fallback rules so a missing Network Extension entitlement never
/// blocks teleport — the user can switch to LocalDevVPN / AmneziaWG.
enum VPNModeFallback {
    static let defaultsKey = "locus.vpnMode"
    static let fallbackMessageKey = "locus.vpnFallbackMessage"

    static let entitlementMissingMessage =
        "This signing certificate cannot start the built-in loopback VPN (Network Extension / packet-tunnel-provider). Switch to External VPN (LocalDevVPN / AmneziaWG). Teleport still works with an external tunnel."

    static let managerFailedMessage =
        "The built-in loopback VPN could not load or start. Switch to External VPN (LocalDevVPN / AmneziaWG) and connect that tunnel instead."

    static func storedMode(defaults: UserDefaults = .standard) -> VPNMode {
        guard let raw = defaults.string(forKey: defaultsKey),
              let mode = VPNMode(rawValue: raw) else {
            return .builtIn
        }
        return mode
    }

    static func setMode(_ mode: VPNMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: defaultsKey)
    }

    /// If built-in VPN cannot run, keep the rest of the app usable and
    /// recommend External VPN without forcing a mode change until the user taps.
    static func evaluate(
        preferred: VPNMode,
        entitlementPresent: Bool,
        managerLoadFailed: Bool,
        startFailed: Bool
    ) -> (effectiveMode: VPNMode, canUseBuiltIn: Bool, message: String?) {
        if preferred == .external {
            return (.external, entitlementPresent && !managerLoadFailed, nil)
        }
        if !entitlementPresent {
            return (.builtIn, false, entitlementMissingMessage)
        }
        if managerLoadFailed || startFailed {
            return (.builtIn, false, managerFailedMessage)
        }
        return (.builtIn, true, nil)
    }

    static func shouldOfferExternalSwitch(message: String?) -> Bool {
        guard let message, !message.isEmpty else { return false }
        return true
    }

    static func looksLikeMissingEntitlement(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return lowered.contains("entitlement")
            || lowered.contains("permission")
            || lowered.contains("packet-tunnel")
            || lowered.contains("network extension")
            || lowered.contains("not authorized")
            || lowered.contains("configuration is invalid")
    }
}
