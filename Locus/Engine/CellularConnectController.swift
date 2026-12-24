import Foundation
import UIKit

@MainActor
final class CellularConnectController: ObservableObject {
    @Published var machine = CellularConnectMachine()
    @Published var shortcutName: String
    @Published var showSetupGuide = false
    @Published var statusMessage: String?

    init() {
        shortcutName = CellularConnectMachine.storedShortcutName()
        machine.shortcutName = shortcutName
    }

    func updateShortcutName(_ name: String) {
        shortcutName = name
        machine.shortcutName = name
        CellularConnectMachine.setShortcutName(name)
    }

    func openShortcutsApp() {
        UIApplication.shared.open(CellularConnectMachine.shortcutsAppURL)
    }

    func start(
        vpn: LoopbackVPNController,
        session: SpoofSession,
        pairing: PairingStore
    ) async {
        statusMessage = nil
        let pending = session.pin != nil || session.simulated != nil
        let needsBuiltIn = vpn.mode == .builtIn && !vpn.isTunnelConnected
        machine.begin(startBuiltInVPN: needsBuiltIn, hasPendingTeleport: pending)

        if needsBuiltIn {
            let started = await vpn.connectBuiltIn()
            if !started {
                let message = vpn.fallbackMessage
                    ?? "Built-in loopback VPN could not start. Switch to External VPN, connect it, then try Cellular Connect again."
                machine.vpnFailed(message)
                statusMessage = message
                return
            }
            machine.vpnReady()
        } else if vpn.mode == .external, !LocalDevVPN.isConnected {
            let message = "Connect LocalDevVPN or AmneziaWG first, then run Cellular Connect."
            machine.vpnFailed(message)
            statusMessage = message
            return
        }

        launchShortcut()
        statusMessage = "Shortcut launched. After Cellular Data blinks, Locus finishes the developer tunnel."
    }

    func handleOpenURL(_ url: URL, session: SpoofSession, pairing: PairingStore) -> Bool {
        guard machine.handleConnectURL(url) else { return false }
        Task { await finishHandshake(session: session, pairing: pairing) }
        return true
    }

    func handleBecameActive(session: SpoofSession, pairing: PairingStore) {
        guard machine.handleReturnToApp() else { return }
        Task { await finishHandshake(session: session, pairing: pairing) }
    }

    func finishHandshake(session: SpoofSession, pairing: PairingStore) async {
        guard machine.phase == .handshaking else { return }
        statusMessage = "Establishing developer tunnel…"

        if !pairing.hasPairingFile {
            machine.handshakeFailed("Import an RPPairing file in Settings first.")
            statusMessage = machineFailure
            return
        }

        if let coordinate = session.simulated ?? session.pin {
            session.teleport(to: coordinate, pairing: pairing)
            if session.status == .active {
                machine.handshakeSucceeded()
                statusMessage = "Developer tunnel is up. Cellular Data can stay on."
            } else {
                let message = session.lastError ?? "Could not open the developer tunnel."
                machine.handshakeFailed(message)
                statusMessage = message
            }
            return
        }

        // No pin yet — still treat a live tunnel as success so the user can teleport next.
        if LocalDevVPN.isConnected {
            machine.handshakeSucceeded()
            statusMessage = "Loopback tunnel is connected. Drop a pin and teleport."
        } else {
            machine.handshakeFailed("Loopback tunnel is not connected.")
            statusMessage = machineFailure
        }
    }

    private var machineFailure: String? {
        if case .failed(let message) = machine.phase { return message }
        return nil
    }

    private func launchShortcut() {
        guard let url = CellularConnectMachine.shortcutRunURL(name: shortcutName) else { return }
        UIApplication.shared.open(url)
    }
}
