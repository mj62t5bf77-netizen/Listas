import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    @State private var confirmWipe = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Mi código") {
                    QRCodeView(text: messenger.myInvitation.qrString)
                        .frame(maxWidth: 240)
                        .frame(maxWidth: .infinity)
                    LabeledContent("Nombre", value: messenger.db.displayName)
                }
                Section {
                    LabeledContent("Cifrado", value: "Double Ratchet + X25519")
                    LabeledContent("Algoritmo", value: "ChaCha20-Poly1305")
                    LabeledContent("Remitente", value: "Sellado")
                    LabeledContent("Claves", value: "Solo en este iPhone")
                } header: {
                    Text("Seguridad")
                } footer: {
                    Text("Tus claves no se copian a iCloud ni a las copias de seguridad. Si cambias de teléfono tendrás que volver a escanear los QR de tus contactos.")
                }
                Section {
                    Button("Borrar todo de este dispositivo", role: .destructive) { confirmWipe = true }
                }
            }
            .navigationTitle("Ajustes")
            .toolbar { Button("Listo") { dismiss() } }
            .confirmationDialog("Se borrarán tu identidad, contactos, mensajes y adjuntos. No se puede deshacer.",
                                isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Borrar todo", role: .destructive) {
                    messenger.wipeEverything()
                    dismiss()
                }
            }
        }
    }
}
