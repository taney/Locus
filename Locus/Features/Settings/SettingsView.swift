import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var vpn: LoopbackVPNController
    @EnvironmentObject private var connect: SmartConnectController
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var showPairOnDevice = false
    @State private var showNameEasterEgg = false
    @State private var showCellularSetup = ScreenshotDemo.openCellular
    @State private var didScrollAbout = false
    @State private var tunnelIP = TunnelConfig.targetIP
    @State private var localDevVPNInstalled = LocalDevVPN.isInstalled
    @Environment(\.scenePhase) private var scenePhase

    private var supportsOnDevicePairing: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    private var tunnelStatusText: String {
        if connect.loopbackReady {
            if vpn.builtInState.isConnected { return "Built-in VPN connected" }
            if LocalDevVPN.isConnected { return "Local loopback connected" }
            if connect.snapshot.vpnKind == .remoteLoopback { return "OpenWrt loopback ready" }
            return "Developer tunnel ready"
        }
        if connect.loopbackPathReady {
            if connect.snapshot.vpnKind == .remoteLoopback || LocalDevVPN.isRemoteVPNRouteToPeer {
                return "OpenWrt path up — daemon asleep"
            }
            return "Loopback path up — daemon asleep"
        }
        return vpn.statusLabel
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section {
                    Label {
                        Text(pairing.hasPairingFile ? "RPPairing file installed" : "No pairing file")
                    } icon: {
                        Image(systemName: pairing.hasPairingFile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(pairing.hasPairingFile ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }

                    if supportsOnDevicePairing {
                        Button {
                            showPairOnDevice = true
                        } label: {
                            Label("Pair on this iPhone", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        }
                    }

                    Button("Import RPPairing file…") { showImporter = true }
                    Button("Paste RPPairing from clipboard") {
                        do {
                            try pairing.importPairingFromClipboard()
                        } catch {
                            session.lastError = error.localizedDescription
                        }
                    }
                    if pairing.hasPairingFile {
                        Button("Remove pairing file", role: .destructive) {
                            try? pairing.removePairing()
                        }
                    }
                } header: {
                    Text("Developer pairing")
                } footer: {
                    Text(supportsOnDevicePairing
                         ? "On iOS 27, use Pair on this iPhone — no computer. Locus advertises a pairable host; confirm the 6-digit code under Settings › Privacy & Security › Developer Mode › Pair with Host. On older iOS, import an RPPairing file from idevice_pair (not a SideStore lockdown .mobiledevicepairing). LiveContainer: enable Fix File Picker on Locus, or use Paste / Share → LiveContainer → Locus."
                         : "Import an RPPairing file from idevice_pair (not a SideStore lockdown .mobiledevicepairing). If the file picker fails (common in LiveContainer), enable Fix File Picker on the app, share the file into LiveContainer → Locus, or copy the plist and use Paste.")
                }

                Section {
                    Toggle("Auto-Connect on Launch", isOn: Binding(
                        get: { connect.autoConnectOnLaunch },
                        set: { connect.setAutoConnect($0) }
                    ))
                    Toggle("Restore Previous VPN", isOn: Binding(
                        get: { connect.restorePreviousVPN },
                        set: { connect.setRestorePreviousVPN($0) }
                    ))
                    Text("Off by default. Cellular Data is always turned back on after a blink, even if the developer tunnel fails. Turn this on to also reconnect a WireGuard VPN that does not provide loopback. OpenWrt VPNs that already provide loopback are restored automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await connect.restartAndHeal(vpn: vpn, session: session, pairing: pairing) }
                    } label: {
                        Label("Restart / Heal Connection", systemImage: "arrow.clockwise.circle")
                    }
                    Picker("VPN mode", selection: Binding(
                        get: { vpn.mode },
                        set: { vpn.setMode($0) }
                    )) {
                        ForEach(VPNMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)

                    LabeledContent("Status") {
                        Text(tunnelStatusText)
                            .foregroundStyle(connect.loopbackReady ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }

                    Button {
                        Task { await vpn.toggleConnection() }
                    } label: {
                        Label(
                            vpn.mode == .builtIn
                                ? (vpn.builtInState.isConnected ? "Disconnect built-in VPN" : "Connect built-in VPN")
                                : (localDevVPNInstalled ? "Open LocalDevVPN" : "Get LocalDevVPN (App Store)"),
                            systemImage: vpn.isTunnelConnected ? "lock.shield.fill" : "lock.shield"
                        )
                    }

                    if let fallback = vpn.fallbackMessage {
                        Text(fallback)
                            .font(.footnote)
                            .foregroundStyle(LocusTheme.statusWarn)
                        Button("Switch to External VPN") {
                            vpn.switchToExternalVPN()
                        }
                    }

                    TextField("Device tunnel IP", text: $tunnelIP)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            TunnelConfig.setTargetIP(tunnelIP)
                        }
                    Button("Save tunnel IP") {
                        TunnelConfig.setTargetIP(tunnelIP)
                    }

                    if vpn.mode == .external {
                        Button {
                            if localDevVPNInstalled {
                                LocalDevVPN.openInstalled()
                            } else {
                                LocalDevVPN.openAppStore()
                            }
                        } label: {
                            Label(
                                localDevVPNInstalled ? "Open LocalDevVPN" : "Get LocalDevVPN (App Store)",
                                systemImage: localDevVPNInstalled ? "lock.shield.fill" : "arrow.down.app.fill"
                            )
                        }
                    }
                } header: {
                    Text("Tunnel")
                } footer: {
                    Text("Built-in Loopback VPN routes only \(TunnelConfig.defaultIP)/32 on this iPhone — no external traffic. If this signing certificate lacks the Network Extension entitlement, switch to External VPN. Default tunnel IP is 10.7.0.1.")
                }

                Section {
                    LabeledContent("Shortcut") {
                        Text(connect.shortcutName)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Connect") {
                        Text(connect.statusLabel)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        showCellularSetup = true
                    } label: {
                        Label("Cellular Setup", systemImage: "list.number")
                    }
                    if let status = connect.statusMessage {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Cellular Data blink")
                } footer: {
                    Text("Connect snapshots Wi-Fi, Cellular, and VPN first. The unified Shortcut blinks Cellular Data, returns at locus://connect?stage=blinked, then restores Cellular or the previous VPN. Restart / Heal recovers a stuck blink.")
                }

                Section("Privacy") {
                    Text("Fully on-device. Favorites and recents stay in UserDefaults. No analytics, no accounts, nothing uploaded.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("About") {
                    LabeledContent("Version", value: AppVersion.marketing)
                        .id("about")
                    LabeledContent("Build", value: AppVersion.build)
                    Text(AppVersion.aboutLine)
                        .font(.headline)
                    LabeledContent("Engine", value: "idevice DVT location simulation")
                    Text("This app is a fork of Locus by ChrisMack32. Location injection uses the MIT-licensed idevice FFI (jkcoxson/idevice). The built-in loopback tunnel is modeled after LocalDevVPN by jkcoxson and SiamSadik.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Locus is free and open source (MIT). Fully on-device — no analytics.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        showNameEasterEgg = true
                    } label: {
                        Text("locus, n. — a place. From the Latin for where you are.")
                            .font(.footnote.italic())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-locusScreenshotAbout"), !didScrollAbout {
                    didScrollAbout = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        withAnimation { proxy.scrollTo("about", anchor: .top) }
                    }
                }
            }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        TunnelConfig.setTargetIP(tunnelIP)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showImporter) {
            PairingDocumentPicker(
                onPick: { url in
                    showImporter = false
                    do {
                        try pairing.importPairing(from: url)
                    } catch {
                        session.lastError = error.localizedDescription
                    }
                },
                onCancel: { showImporter = false }
            )
            .ignoresSafeArea()
        }
            .sheet(isPresented: $showPairOnDevice) {
                PairOnDeviceView()
                    .environmentObject(pairing)
            }
            .fullScreenCover(isPresented: $showNameEasterEgg) {
                LocusEasterEggView()
            }
            .sheet(isPresented: $showCellularSetup) {
                CellularSetupView()
                    .environmentObject(connect)
            }
            .onAppear {
                localDevVPNInstalled = LocalDevVPN.isInstalled
                vpn.refresh()
                Task { await connect.refreshLoopback(vpn: vpn) }
                if ScreenshotDemo.openCellular {
                    showCellularSetup = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    localDevVPNInstalled = LocalDevVPN.isInstalled
                    vpn.refresh()
                    Task { await connect.refreshLoopback(vpn: vpn) }
                }
            }
        }
    }
}

struct PlacesView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @Environment(\.dismiss) private var dismiss

    @State private var placeToRename: SavedPlace?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Favorites") {
                    if session.favorites.isEmpty {
                        Text("Star a pin from the map to save it.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.favorites) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeFavorite(place)
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                                Button {
                                    placeToRename = place
                                    renameText = place.name
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                .tint(.gray)
                            }
                    }
                }

                Section("Recents") {
                    if session.recents.isEmpty {
                        Text("Teleports show up here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.recents) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeRecent(place)
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                            }
                    }
                }
            }
            .navigationTitle("Places")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename Favorite", isPresented: Binding(
                get: { placeToRename != nil },
                set: { if !$0 { placeToRename = nil } }
            )) {
                TextField("Name", text: $renameText)
                Button("Cancel", role: .cancel) {
                    placeToRename = nil
                }
                Button("Save") {
                    if let place = placeToRename {
                        session.renameFavorite(place, to: renameText)
                    }
                    placeToRename = nil
                }
            } message: {
                Text("Choose a name you’ll recognize later.")
            }
        }
    }

    private func placeButton(_ place: SavedPlace) -> some View {
        Button {
            session.teleport(to: place.coordinate, pairing: pairing)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).foregroundStyle(.primary)
                Text(String(format: "%.5f, %.5f", place.latitude, place.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}
