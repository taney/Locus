import Foundation
@preconcurrency import NetworkExtension

/// Owns the embedded packet-tunnel configuration and publishes live status.
@MainActor
final class LoopbackVPNController: ObservableObject {
    @Published var mode: VPNMode
    @Published private(set) var builtInState: VPNConnectionState = .disconnected
    @Published private(set) var fallbackMessage: String?
    @Published private(set) var lastError: String?
    @Published var externalConnected = LocalDevVPN.isConnected

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?

    init() {
        mode = VPNModeFallback.storedMode()
        refreshExternal()
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }

    var isTunnelConnected: Bool {
        switch mode {
        case .builtIn:
            return builtInState.isConnected || LocalDevVPN.isConnected
        case .external:
            return LocalDevVPN.isConnected
        }
    }

    var statusLabel: String {
        switch mode {
        case .builtIn:
            if builtInState.isConnected { return "Built-in VPN connected" }
            if LocalDevVPN.isConnected { return "Local loopback connected" }
            if LocalDevVPN.isRemoteVPNRouteToPeer { return "OpenWrt VPN path up" }
            return builtInState.label
        case .external:
            if LocalDevVPN.isConnected { return "External VPN connected" }
            if LocalDevVPN.isRemoteVPNRouteToPeer { return "OpenWrt VPN path up" }
            return "External VPN not connected"
        }
    }

    func setMode(_ newMode: VPNMode) {
        mode = newMode
        VPNModeFallback.setMode(newMode)
        if newMode == .external {
            fallbackMessage = nil
        }
        refresh()
    }

    func switchToExternalVPN() {
        setMode(.external)
        fallbackMessage = nil
    }

    func refresh() {
        refreshExternal()
        if mode == .builtIn {
            Task { await loadManager(startIfNeeded: false) }
        }
    }

    func refreshExternal() {
        externalConnected = LocalDevVPN.isConnected
        if mode == .builtIn, let connection = manager?.connection {
            builtInState = Self.map(connection.status)
        }
    }

    func toggleConnection() async {
        switch mode {
        case .builtIn:
            if builtInState.isConnected {
                await disconnectBuiltIn()
            } else {
                await connectBuiltIn()
            }
        case .external:
            LocalDevVPN.openOrInstall()
        }
    }

    @discardableResult
    func connectBuiltIn() async -> Bool {
        lastError = nil
        builtInState = .connecting
        let loaded = await loadManager(startIfNeeded: false)
        guard loaded, let manager else {
            applyFallback(managerLoadFailed: true, startFailed: false)
            builtInState = .unavailable
            return false
        }

        do {
            try await save(manager)
            try manager.connection.startVPNTunnel(options: [
                LoopbackTunnelSettings.ifaceConfigurationKey: LoopbackTunnelSettings.defaultIfaceIP as NSString,
                LoopbackTunnelSettings.peerConfigurationKey: TunnelConfig.targetIP as NSString,
            ])
            observe(manager)
            builtInState = Self.map(manager.connection.status)
            // Give the extension a moment to come up.
            for _ in 0..<20 {
                if manager.connection.status == .connected {
                    builtInState = .connected
                    fallbackMessage = nil
                    return true
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            builtInState = Self.map(manager.connection.status)
            if builtInState.isConnected {
                fallbackMessage = nil
                return true
            }
            applyFallback(managerLoadFailed: false, startFailed: true)
            builtInState = .failed
            return false
        } catch {
            lastError = error.localizedDescription
            applyFallback(managerLoadFailed: false, startFailed: true)
            builtInState = .failed
            return false
        }
    }

    func disconnectBuiltIn() async {
        builtInState = .disconnecting
        manager?.connection.stopVPNTunnel()
        builtInState = .disconnected
        refreshExternal()
    }

    @discardableResult
    private func loadManager(startIfNeeded: Bool) async -> Bool {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            let existing = managers.first { candidate in
                (candidate.protocolConfiguration as? NETunnelProviderProtocol)?
                    .providerBundleIdentifier == LoopbackTunnelSettings.providerBundleIdentifier
            }
            let manager = existing ?? NETunnelProviderManager()
            configure(manager)
            self.manager = manager
            observe(manager)
            builtInState = Self.map(manager.connection.status)
            fallbackMessage = nil
            if startIfNeeded, manager.connection.status != .connected {
                return await connectBuiltIn()
            }
            return true
        } catch {
            lastError = error.localizedDescription
            applyFallback(managerLoadFailed: true, startFailed: false)
            builtInState = .unavailable
            return false
        }
    }

    private func configure(_ manager: NETunnelProviderManager) {
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = LoopbackTunnelSettings.providerBundleIdentifier
        proto.serverAddress = LoopbackTunnelSettings.serverAddress
        proto.providerConfiguration = LoopbackTunnelSettings.providerConfiguration(
            ifaceIP: LoopbackTunnelSettings.defaultIfaceIP,
            peerIP: TunnelConfig.targetIP
        )
        manager.protocolConfiguration = proto
        manager.localizedDescription = LoopbackTunnelSettings.localizedDescription
        manager.isEnabled = true
    }

    private func save(_ manager: NETunnelProviderManager) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.saveToPreferences { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    manager.loadFromPreferences { loadError in
                        if let loadError {
                            continuation.resume(throwing: loadError)
                        } else {
                            continuation.resume()
                        }
                    }
                }
            }
        }
    }

    private func observe(_ manager: NETunnelProviderManager) {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: manager.connection,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.builtInState = Self.map(manager.connection.status)
                self.refreshExternal()
            }
        }
    }

    private func applyFallback(managerLoadFailed: Bool, startFailed: Bool) {
        let result = VPNModeFallback.evaluate(
            preferred: mode,
            entitlementPresent: true,
            managerLoadFailed: managerLoadFailed,
            startFailed: startFailed
        )
        fallbackMessage = result.message
        if let lastError, VPNModeFallback.looksLikeMissingEntitlement(lastError) {
            fallbackMessage = VPNModeFallback.entitlementMissingMessage
        }
    }

    private static func map(_ status: NEVPNStatus) -> VPNConnectionState {
        switch status {
        case .invalid: return .unavailable
        case .disconnected: return .disconnected
        case .connecting: return .connecting
        case .connected: return .connected
        case .reasserting: return .connecting
        case .disconnecting: return .disconnecting
        @unknown default: return .disconnected
        }
    }
}
