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
    /// RemotePairing / developer tunnel. Lockdown `62078` is the wrong probe:
    /// Locus opens `tunnel_create_rppairing` on `49152`.
    static let probePort: UInt16 = 49152
    /// Local loopback answers immediately. A shorter cap keeps the ready-poll
    /// from sitting on an unreachable probe.
    static let probeTimeout: TimeInterval = 0.4

    /// `daemonReady` means `remotepairingd` accepted TCP on 49152.
    /// A live OpenWrt or loopback *path* is not enough on cellular.
    static func decide(daemonReady: Bool, path: NetworkPathKind) -> SmartConnectAction {
        if daemonReady {
            return .alreadyReady
        }
        switch path {
        case .cellular:
            return .runCellularShortcut
        case .wifi, .other, .unknown:
            return .startVPNOnly
        }
    }

    /// Back-compat name used by older tests / call sites.
    static func decide(loopbackReachable: Bool, path: NetworkPathKind) -> SmartConnectAction {
        decide(daemonReady: loopbackReachable, path: path)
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
