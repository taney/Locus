import SwiftUI
import NetworkExtension

struct RootView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var vpn: LoopbackVPNController
    @EnvironmentObject private var connect: SmartConnectController
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showSettings = ScreenshotDemo.openSettings
    @State private var showPlaces = false

    var body: some View {
        // Bottom chrome is a sibling overlay aligned to the bottom — no full-screen
        // Spacer layer that can steal / pass map taps through the tray.
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                MapHomeView()

                BottomControlsView(
                    showSettings: $showSettings,
                    showPlaces: $showPlaces
                )
                .frame(maxWidth: chromeMaxWidth(for: geo.size))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showPlaces) {
            PlacesView()
        }
        .alert("Locus", isPresented: Binding(
            get: { session.lastError != nil },
            set: { if !$0 { session.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { session.lastError = nil }
        } message: {
            Text(session.lastError ?? "")
        }
        .onAppear {
            if ScreenshotDemo.openSettings || ScreenshotDemo.openCellular
                || ProcessInfo.processInfo.arguments.contains("-locusScreenshotAbout") {
                showSettings = true
            }
            vpn.refresh()
            Task { await connect.refreshLoopback(vpn: vpn) }
        }
    }

    /// Unfolded iPhone Duo / regular width: keep the tray readable instead of
    /// stretching edge to edge. Compact phones still use the full width.
    private func chromeMaxWidth(for size: CGSize) -> CGFloat {
        if horizontalSizeClass == .regular || size.width > 700 {
            return min(560, size.width)
        }
        return size.width
    }
}

struct StatusBarView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var vpn: LoopbackVPNController
    @EnvironmentObject private var connect: SmartConnectController
    @Environment(\.scenePhase) private var scenePhase

    @EnvironmentObject private var pairing: PairingStore

    private var title: String {
        switch session.status {
        case .idle:
            return connect.statusLabel
        case .connecting:
            return "Connecting…"
        case .active:
            return "Spoofing"
        case .reconnecting:
            return "Reconnecting…"
        case .dropped(let reason):
            return reason.isEmpty ? "Disconnected" : "Disconnected — \(reason)"
        }
    }

    private var color: Color {
        switch session.status {
        case .active: return LocusTheme.statusGood
        case .connecting, .reconnecting: return LocusTheme.statusWarn
        case .dropped: return LocusTheme.statusBad
        case .idle:
            if connect.needsHeal { return LocusTheme.statusBad }
            if connect.loopbackReady { return LocusTheme.statusGood }
            if connect.loopbackPathReady { return LocusTheme.statusWarn }
            return Color.primary.opacity(0.55)
        }
    }

    var body: some View {
        Button {
            if connect.needsHeal || session.status.isDropped {
                Task { await connect.restartAndHeal(vpn: vpn, session: session, pairing: pairing) }
            }
        } label: {
            statusContent
        }
        .buttonStyle(.plain)
        .disabled(!(connect.needsHeal || session.status.isDropped))
            .onAppear { refreshTunnel() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshTunnel() }
            }
            .onChange(of: session.status) { _, _ in
                refreshTunnel()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
                refreshTunnel()
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    refreshTunnel()
                }
            }
    }

    private var statusContent: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.7), radius: 4)

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 8)

            if case .active = session.status, let sim = session.simulated {
                Text(String(format: "%.4f, %.4f", sim.latitude, sim.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else if connect.needsHeal {
                Text("Heal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LocusTheme.statusWarn)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .locusGlass(.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func refreshTunnel() {
        vpn.refreshExternal()
        Task { await connect.refreshLoopback(vpn: vpn) }
    }
}

struct BottomControlsView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var vpn: LoopbackVPNController
    @EnvironmentObject private var connect: SmartConnectController
    @Binding var showSettings: Bool
    @Binding var showPlaces: Bool

    private let trayShape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    var body: some View {
        VStack(spacing: 12) {
            if session.joystickActive {
                JoystickPad { vector in
                    session.updateJoystick(vector: vector)
                }
                .frame(width: 148, height: 148)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            HStack(spacing: 8) {
                ForEach(TravelMode.allCases) { mode in
                    let selected = session.travelMode == mode
                    Button {
                        session.travelMode = mode
                    } label: {
                        Image(systemName: mode.icon)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(selected ? .black : .primary)
                            .frame(width: 44, height: 40)
                            .background(
                                Capsule().fill(selected ? LocusTheme.accent : Color.primary.opacity(0.08))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                trayIcon("gearshape.fill") { showSettings = true }
                trayIcon("star.fill") { showPlaces = true }

                Button {
                    if session.joystickActive {
                        session.stopJoystick()
                    } else {
                        session.startJoystick(pairing: pairing)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.circle.and.hand.point.up.left.fill")
                        Text(session.joystickActive ? "On" : "Joy")
                            .lineLimit(1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(session.joystickActive ? .black : .primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule().fill(session.joystickActive ? LocusTheme.accentSecondary : Color.primary.opacity(0.08))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                if session.isSpoofing {
                    Button {
                        session.stop(pairing: pairing)
                        connect.restoreRemoteVPNAfterStop()
                    } label: {
                        Text("Stop")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 72)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 8)
                            .background(Capsule().fill(LocusTheme.danger))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if !connect.loopbackReady {
                    Button {
                        Task { await connect.connect(vpn: vpn, session: session, pairing: pairing) }
                    } label: {
                        Text(connect.isConnecting ? "…" : "Connect")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(minWidth: 96)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 10)
                            .background(Capsule().fill(LocusTheme.accent))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(connect.isConnecting || session.isBusy)
                } else {
                    Button {
                        guard let pin = session.pin else {
                            session.lastError = "Tap the map to drop a pin first."
                            return
                        }
                        Task { await connect.teleportOrConnect(vpn: vpn, session: session, pairing: pairing) }
                    } label: {
                        Text("Teleport")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(minWidth: 96)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 10)
                            .background(Capsule().fill(LocusTheme.accent))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isBusy)
                }
            }
        }
        .padding(14)
        .locusGlass(.regular, in: trayShape)
        // Whole tray absorbs taps so near-misses don't fall through to the map.
        .contentShape(trayShape)
    }

    private func trayIcon(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

struct IconButton: View {
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .locusGlass(.interactive, in: Circle())
        .foregroundStyle(.primary)
    }
}
