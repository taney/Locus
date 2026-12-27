import SwiftUI
import UIKit

struct CellularSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var connect: SmartConnectController

    @State private var shortcutName: String = CellularConnectMachine.storedShortcutName()
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cellular Connect")
                            .font(.title.weight(.bold))
                        Text("Import the unified Locus Cellular Connect Shortcut. Locus sends phase1, phase1_keep_vpn, restore_cellular, or restore_vpn and waits for locus://connect?stage=blinked / stage=done. An already-imported Shortcut with those four inputs does not need to be replaced.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        shareButton("Locus Cellular Connect", file: "Locus Cellular Connect.shortcut")
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        step(1, "phase1 / phase1_keep_vpn", "phase1 turns td-home On Demand off and disconnects it, then Cellular Data Off → localdevvpn://enable → locus://connect?stage=blinked. phase1_keep_vpn keeps OpenWrt.")
                        step(2, "OpenWrt restore", "If this blink kept OpenWrt, Locus immediately runs restore_cellular so Cellular Data is back on before the daemon retry.")
                        step(3, "Locus", "Waits for LocalDevVPN only when this blink started it, then connects 10.7.0.1:49152 and sets the location if one is already chosen.")
                        step(4, "restore_cellular or restore_vpn", "If no location is chosen yet, restore_cellular turns Cellular Data back on and LocalDevVPN stays up until you pick a place. After the location is set, restore_vpn turns Cellular Data on, disconnects LocalDevVPN, and turns td-home On Demand back on.")
                        step(5, "stage=done", "The simulated location stays active after td-home returns. A failed attempt restores the network and stops.")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .locusGlass(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("OpenWrt / previous VPN")
                            .font(.headline)
                        Text("On a fresh import, pick td-home on the phase1 Set On Demand Off and Disconnect lines. On restore_vpn, pick LocalDevVPN for Set On Demand Off and Disconnect, then pick td-home for the final Set On Demand On. Do not use Connect for td-home: iOS disables that profile while LocalDevVPN holds the slot. Also turn OFF Connect On Demand on LocalDevVPN in iOS Settings → VPN → LocalDevVPN (i).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Shortcut name")
                            .font(.subheadline.weight(.semibold))
                        TextField("Locus Cellular Connect", text: $shortcutName)
                            .textInputAutocapitalization(.words)
                            .padding(12)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text("Default name is Locus Cellular Connect. Locus opens shortcuts://run-shortcut?name=…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        connect.updateShortcutName(shortcutName)
                        connect.openShortcutsApp()
                    } label: {
                        Label("Open Apple Shortcuts", systemImage: "arrow.up.forward.app.fill")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Capsule().fill(LocusTheme.accent))
                    }
                    .buttonStyle(.plain)
                }
                .padding(24)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Cellular Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        connect.updateShortcutName(shortcutName)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showShare) {
                if let shareURL {
                    ShareSheet(items: [shareURL])
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func shareButton(_ title: String, file: String) -> some View {
        Button {
            if let url = connect.bundledShortcutURL(named: file) {
                shareURL = url
                showShare = true
            }
        } label: {
            Label("Import \(title)", systemImage: "square.and.arrow.down")
                .font(.headline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .locusGlass(.interactive, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .frame(width: 22, height: 22)
                .background(LocusTheme.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
