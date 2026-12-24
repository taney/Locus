import Foundation
import Network

enum LoopbackProbe {
    /// Fast reachability check: existing tunnel route, then TCP to lockdown
    /// (`10.7.0.1:62078`) with a ~600 ms timeout. Connection refused still
    /// means the peer is on the loopback path.
    static func isReachable(
        host: String = TunnelConfig.targetIP,
        port: UInt16 = SmartConnectMachine.probePort,
        timeout: TimeInterval = SmartConnectMachine.probeTimeout
    ) async -> Bool {
        if LocalDevVPN.isConnected {
            return true
        }
        return await tcpReachable(host: host, port: port, timeout: timeout)
    }

    static func tcpReachable(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port) ?? 62078,
                using: .tcp
            )
            let lock = NSLock()
            var finished = false

            func finish(_ value: Bool) {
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
                    finish(true)
                case .failed(let error), .waiting(let error):
                    if isPeerReachable(error) {
                        finish(true)
                    } else if case .failed = state {
                        finish(false)
                    }
                default:
                    break
                }
            }
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }

    static func isPeerReachable(_ error: NWError) -> Bool {
        if case .posix(let code) = error {
            return code == .ECONNREFUSED || code == .ECONNRESET
        }
        return false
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
