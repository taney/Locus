import SwiftUI

struct CellularSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var cellular: CellularConnectController

    @State private var shortcutName: String = CellularConnectMachine.storedShortcutName()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cellular Connect")
                            .font(.title.weight(.bold))
                        Text("On iOS 27.1+, briefly turning Cellular Data off while the loopback VPN is connected lets remotepairingd / DVT come up without Wi‑Fi. iOS does not let third-party apps toggle Cellular Data, so Locus runs a 3-action Shortcut you create once.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        step(1, "Set Cellular Data", "Off")
                        step(2, "Open Locus", "or open locus://connect")
                        step(3, "Wait 4 seconds, then Set Cellular Data", "On")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .locusGlass(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Shortcut name")
                            .font(.subheadline.weight(.semibold))
                        TextField("Locus Cellular Blink", text: $shortcutName)
                            .textInputAutocapitalization(.words)
                            .padding(12)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text("Default name is Locus Cellular Blink. Locus opens shortcuts://run-shortcut?name=…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label("Create it in Shortcuts", systemImage: "square.stack.3d.up.fill")
                            .font(.headline)
                        Text("Open Shortcuts → + → add the three actions above, in order. Name the shortcut exactly as shown here. Then return to Locus and tap Cellular Connect.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        cellular.updateShortcutName(shortcutName)
                        cellular.openShortcutsApp()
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
                        cellular.updateShortcutName(shortcutName)
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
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
