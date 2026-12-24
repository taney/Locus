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
                        Text("On Cellular, Connect runs a Shortcut that blinks Cellular Data, enables the loopback VPN, and returns to Locus. Import a ready-made Shortcut below, or recreate it yourself.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        shareButton("Locus Cellular Connect", file: "Locus-Cellular-Connect.shortcut")
                        shareButton("Locus OpenWrt Handoff", file: "Locus-OpenWrt-Handoff.shortcut")
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        step(1, "Set Cellular Data", "Off")
                        step(2, "Open URL", "localdevvpn://enable")
                        step(3, "Wait 2 seconds, then open", "locus://connect")
                        step(4, "Wait 3 seconds, then Set Cellular Data", "On")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .locusGlass(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("OpenWrt handoff")
                            .font(.headline)
                        Text("Locus OpenWrt Handoff uses the same blink, then waits 2 seconds and connects your OpenWrt WireGuard profile. On import, pick that VPN once.")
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
