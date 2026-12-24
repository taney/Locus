import Foundation
import Network

/// Result of probing `10.7.0.1` for the developer tunnel.
///
/// A TCP reset / refuse means the loopback *path* works (OpenWrt reflected the
/// packet, or a local VPN did) but `remotepairingd` is not listening — the
/// usual cellular-only case. Only `.daemonReady` means Teleport can succeed.
enum LoopbackProbeOutcome: Equatable, Sendable {
    case daemonReady
    case pathOnly
    case unreachable

    var pathReady: Bool { self != .unreachable }
    var daemonReady: Bool { self == .daemonReady }
}

enum LoopbackProbe {
    /// Probe RemotePairing (`10.7.0.1:49152`). Do **not** treat a local or
    /// OpenWrt route as success, and do **not** treat RST/refuse as daemon-ready.
    static func probe(
        host: String = TunnelConfig.targetIP,
        port: UInt16 = SmartConnectMachine.probePort,
        timeout: TimeInterval = SmartConnectMachine.probeTimeout
    ) async -> LoopbackProbeOutcome {
        await tcpProbe(host: host, port: port, timeout: timeout)
    }

    /// True only when `remotepairingd` accepts the TCP handshake.
    static func isReachable(
        host: String = TunnelConfig.targetIP,
        port: UInt16 = SmartConnectMachine.probePort,
        timeout: TimeInterval = SmartConnectMachine.probeTimeout
    ) async -> Bool {
        await probe(host: host, port: port, timeout: timeout).daemonReady
    }

    static func tcpProbe(host: String, port: UInt16, timeout: TimeInterval) async -> LoopbackProbeOutcome {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port) ?? 49152,
                using: .tcp
            )
            let lock = NSLock()
            var finished = false

            func finish(_ value: LoopbackProbeOutcome) {
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.daemonReady)
                case .failed(let error), .waiting(let error):
                    if isDaemonAsleep(error) {
                        finish(.pathOnly)
                    } else if case .failed = state {
                        finish(.unreachable)
                    }
                default:
                    break
                }
            }
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                finish(.unreachable)
            }
        }
    }

    /// Kept for older call sites that only needed a boolean path check.
    static func tcpReachable(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        await tcpProbe(host: host, port: port, timeout: timeout).daemonReady
    }

    /// RST / connection refused: the packet reached the phone, daemon is down.
    static func isDaemonAsleep(_ error: NWError) -> Bool {
        if case .posix(let code) = error {
            return code == .ECONNREFUSED || code == .ECONNRESET
        }
        return false
    }

    static func isPeerReachable(_ error: NWError) -> Bool {
        isDaemonAsleep(error)
    }
}

@MainActor
final class NetworkPathObserver: ObservableObject {
    @Published private(set) var path: NetworkPathKind = .unknown

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "co.taney.locus.path")

    init() {
        monitor.pathUpdateHandler = { [weak self] nwPath in
            let kind = Self.classify(nwPath)
            Task { @MainActor in
                self?.path = kind
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    nonisolated static func classify(_ path: NWPath) -> NetworkPathKind {
        if path.status != .satisfied {
            return .unknown
        }
        if path.usesInterfaceType(.wifi) {
            return .wifi
        }
        if path.usesInterfaceType(.cellular) {
            return .cellular
        }
        return .other
    }
}
