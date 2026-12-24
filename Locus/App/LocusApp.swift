import SwiftUI

@main
struct LocusApp: App {
    @StateObject private var session = SpoofSession()
    @StateObject private var pairing = PairingStore()
    @StateObject private var vpn = LoopbackVPNController()
    @StateObject private var connect = SmartConnectController()
    @AppStorage(SetupGate.defaultsKey) private var setupComplete = false
    @Environment(\.scenePhase) private var scenePhase

    /// Map when setup finished, or when already paired outside this walkthrough.
    private var showMap: Bool {
        if ScreenshotDemo.isEnabled { return true }
        return setupComplete || (pairing.hasPairingFile && !SetupGate.isInProgress)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if showMap {
                    RootView()
                } else {
                    SetupFlowView(initialStep: SetupGate.initialStep(hasPairingFile: pairing.hasPairingFile)) {
                        SetupGate.markComplete()
                        setupComplete = true
                    }
                }
            }
            .environmentObject(session)
            .environmentObject(pairing)
            .environmentObject(vpn)
            .environmentObject(connect)
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                handleIncoming(url)
            }
            .onAppear {
                if ScreenshotDemo.isEnabled {
                    SetupGate.markComplete()
                    setupComplete = true
                    session.pin = ScreenshotDemo.demoCoordinate
                    if ScreenshotDemo.spoofOnLaunch {
                        session.teleport(to: ScreenshotDemo.demoCoordinate, pairing: pairing)
                    }
                }
                if !setupComplete, pairing.hasPairingFile, !SetupGate.isInProgress {
                    SetupGate.markComplete()
                    setupComplete = true
                }
                vpn.refresh()
                connect.refreshAutoConnectDefault(hasPairingFile: pairing.hasPairingFile)
                if showMap, !ScreenshotDemo.isEnabled {
                    Task {
                        await connect.autoConnectIfNeeded(vpn: vpn, session: session, pairing: pairing)
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    vpn.refresh()
                    Task {
                    await connect.healIfNeeded(
                        vpn: vpn,
                        session: session,
                        pairing: pairing,
                        afterKill: false
                    )
                }
                connect.handleBecameActive(session: session, pairing: pairing, vpn: vpn)
                }
            }
        }
    }

    private func handleIncoming(_ url: URL) {
        if connect.handleOpenURL(url, session: session, pairing: pairing, vpn: vpn) {
            return
        }
        let ext = url.pathExtension.lowercased()
        if ["plist", "mobiledevicepairing", "mobiledevicepair"].contains(ext) {
            try? pairing.importPairing(from: url)
        } else if ext == "gpx" {
            NotificationCenter.default.post(name: .locusImportGPX, object: url)
        }
    }
}

extension Notification.Name {
    static let locusImportGPX = Notification.Name("locusImportGPX")
}
