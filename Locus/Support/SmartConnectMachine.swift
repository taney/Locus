import Foundation

enum NetworkPathKind: String, Equatable, Sendable {
    case wifi
    case cellular
    case other
    case unknown
}

enum SmartConnectAction: Equatable, Sendable {
    /// Loopback already answers — skip VPN start and Shortcut hops.
    case alreadyReady
    /// Wi-Fi with no loopback: bring the tunnel up, no Cellular blink.
    case startVPNOnly
    /// Cellular with no loopback: run the Cellular Data blink Shortcut.
    case runCellularShortcut
}

/// Pure decision table for one-tap Connect / Auto-Connect.
enum SmartConnectMachine {
    static let autoConnectKey = "locus.autoConnectOnLaunch"
    static let probeHost = "10.7.0.1"
    static let probePort: UInt16 = 62078
    static let probeTimeout: TimeInterval = 0.6

    static func decide(loopbackReachable: Bool, path: NetworkPathKind) -> SmartConnectAction {
        if loopbackReachable {
            return .alreadyReady
        }
        switch path {
        case .cellular:
            return .runCellularShortcut
        case .wifi, .other, .unknown:
            return .startVPNOnly
        }
    }

    /// ON by default once a pairing file is present, unless the user opted out.
    static func autoConnectEnabled(hasPairingFile: Bool, defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: autoConnectKey) == nil {
            return hasPairingFile
        }
        return defaults.bool(forKey: autoConnectKey)
    }

    static func setAutoConnectEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: autoConnectKey)
    }

    static func statusLabel(loopbackReady: Bool, path: NetworkPathKind) -> String {
        if loopbackReady { return "Loopback Ready" }
        switch path {
        case .wifi: return "Wi-Fi"
        case .cellular: return "Cellular"
        case .other: return "Network"
        case .unknown: return "Checking…"
        }
    }
}
