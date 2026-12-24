import Combine
import Foundation
import UIKit

@MainActor
final class SmartConnectController: ObservableObject {
    @Published var machine = CellularConnectMachine()
    @Published var shortcutName: String
    @Published var statusMessage: String?
    @Published var loopbackReady = false
    @Published var isConnecting = false
    @Published var autoConnectOnLaunch = false

    let pathObserver = NetworkPathObserver()

    private var handshakeInFlight = false
    private var lastConnectCallback: Date?
    private var didAutoConnect = false
    private var pathCancellable: AnyCancellable?

    init() {
        let storedName = CellularConnectMachine.storedShortcutName()
        shortcutName = storedName
        machine.shortcutName = storedName
        autoConnectOnLaunch = SmartConnectMachine.autoConnectEnabled(hasPairingFile: false)
        pathCancellable = pathObserver.$path.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var path: NetworkPathKind { pathObserver.path }

    var statusLabel: String {
        if isConnecting { return "Connecting…" }
        return SmartConnectMachine.statusLabel(loopbackReady: loopbackReady, path: path)
    }

    func refreshAutoConnectDefault(hasPairingFile: Bool) {
        if UserDefaults.standard.object(forKey: SmartConnectMachine.autoConnectKey) == nil {
            autoConnectOnLaunch = hasPairingFile
        }
    }

    func setAutoConnect(_ enabled: Bool) {
        autoConnectOnLaunch = enabled
        SmartConnectMachine.setAutoConnectEnabled(enabled)
    }

    func updateShortcutName(_ name: String) {
        shortcutName = name
        machine.shortcutName = name
        CellularConnectMachine.setShortcutName(name)
    }

    func openShortcutsApp() {
        UIApplication.shared.open(CellularConnectMachine.shortcutsAppURL)
    }

    func bundledShortcutURL(named fileName: String) -> URL? {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension.isEmpty ? "shortcut" : (fileName as NSString).pathExtension
        return Bundle.main.url(forResource: base, withExtension: ext)
            ?? Bundle.main.url(forResource: fileName, withExtension: nil)
    }

    func refreshLoopback(vpn: LoopbackVPNController) async {
        vpn.refreshExternal()
        if vpn.isTunnelConnected || LocalDevVPN.isConnected {
            loopbackReady = true
            return
        }
        loopbackReady = await LoopbackProbe.isReachable()
    }

    func autoConnectIfNeeded(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        refreshAutoConnectDefault(hasPairingFile: pairing.hasPairingFile)
        guard autoConnectOnLaunch, pairing.hasPairingFile, !didAutoConnect else { return }
        didAutoConnect = true
        await connect(vpn: vpn, session: session, pairing: pairing)
    }

    func connect(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        guard !isConnecting else { return }
        isConnecting = true
        statusMessage = nil
        defer { isConnecting = false }

        await refreshLoopback(vpn: vpn)
        let action = SmartConnectMachine.decide(loopbackReachable: loopbackReady, path: path)

        switch action {
        case .alreadyReady:
            machine.reset()
            await finishHandshake(session: session, pairing: pairing, requireArmed: false)
        case .startVPNOnly:
            await startVPNOnly(vpn: vpn, session: session, pairing: pairing)
        case .runCellularShortcut:
            await runCellularShortcut(vpn: vpn, session: session, pairing: pairing)
        }
    }

    func handleOpenURL(_ url: URL, session: SpoofSession, pairing: PairingStore, vpn: LoopbackVPNController) -> Bool {
        guard CellularConnectMachine.isConnectURL(url) else { return false }
        if handshakeInFlight {
            return true
        }
        if let lastConnectCallback, Date().timeIntervalSince(lastConnectCallback) < 1.5 {
            return true
        }
        lastConnectCallback = Date()
        _ = machine.handleConnectURL(url)
        handshakeInFlight = true
        Task {
            await refreshLoopback(vpn: vpn)
            await finishHandshake(session: session, pairing: pairing, requireArmed: false)
            handshakeInFlight = false
        }
        return true
    }

    func handleBecameActive(session: SpoofSession, pairing: PairingStore, vpn: LoopbackVPNController) {
        Task { await refreshLoopback(vpn: vpn) }
        guard machine.handleReturnToApp() else { return }
        guard !handshakeInFlight else { return }
        handshakeInFlight = true
        Task {
            await finishHandshake(session: session, pairing: pairing, requireArmed: true)
            handshakeInFlight = false
        }
    }

    private func startVPNOnly(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        statusMessage = "Starting loopback VPN…"
        if vpn.mode == .builtIn {
            let started = await vpn.connectBuiltIn()
            if !started {
                if vpn.fallbackMessage != nil {
                    vpn.switchToExternalVPN()
                }
                LocalDevVPN.openOrInstall()
            }
        } else {
            LocalDevVPN.openOrInstall()
        }

        for _ in 0..<12 {
            await refreshLoopback(vpn: vpn)
            if loopbackReady { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        if loopbackReady {
            await finishHandshake(session: session, pairing: pairing, requireArmed: false)
        } else {
            statusMessage = vpn.fallbackMessage
                ?? "Loopback is not ready yet. If the VPN prompt appeared, allow it, then tap Connect again."
        }
    }

    private func runCellularShortcut(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        let pending = session.pin != nil || session.simulated != nil
        machine.begin(startBuiltInVPN: false, hasPendingTeleport: pending)
        if vpn.mode == .builtIn, !vpn.isTunnelConnected {
            _ = await vpn.connectBuiltIn()
        }
        launchShortcut()
        statusMessage = "Running \(shortcutName). Locus finishes the tunnel when the Shortcut returns."
    }

    private func finishHandshake(
        session: SpoofSession,
        pairing: PairingStore,
        requireArmed: Bool
    ) async {
        if requireArmed, machine.phase != .handshaking, machine.phase != .armed {
            return
        }
        if machine.phase == .armed {
            _ = machine.handleReturnToApp()
        } else if machine.phase == .idle {
            machine.phase = .handshaking
        }

        statusMessage = "Establishing developer tunnel…"

        if !pairing.hasPairingFile {
            machine.handshakeFailed("Import an RPPairing file in Settings first.")
            statusMessage = "Import an RPPairing file in Settings first."
            session.lastError = statusMessage
            return
        }

        if let coordinate = session.simulated ?? session.pin {
            session.teleport(to: coordinate, pairing: pairing)
            if session.status == .active {
                machine.handshakeSucceeded()
                loopbackReady = true
                statusMessage = "Loopback Ready"
            } else {
                let message = session.lastError ?? "Could not open the developer tunnel."
                machine.handshakeFailed(message)
                statusMessage = message
            }
            return
        }

        if loopbackReady || LocalDevVPN.isConnected {
            machine.handshakeSucceeded()
            loopbackReady = true
            statusMessage = "Loopback Ready. Drop a pin and teleport."
        } else {
            machine.handshakeFailed("Loopback tunnel is not connected.")
            statusMessage = "Loopback tunnel is not connected."
        }
    }

    private func launchShortcut() {
        guard let url = CellularConnectMachine.shortcutRunURL(name: shortcutName) else { return }
        UIApplication.shared.open(url)
    }
}
