import SwiftUI

/// Añadir contacto: cada persona enseña su QR y escanea el de la otra.
/// Escanear en persona garantiza que la clave pública es auténtica (sin intermediarios).
struct AddContactView: View {
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var scanned: Invitation?
    @State private var invalid = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Picker("", selection: $mode) {
                    Text("Mi código").tag(0)
                    Text("Escanear").tag(1)
                }
                .pickerStyle(.segmented)

                if mode == 0 {
                    Text("Pide a tu contacto que escanee este código desde Sigilo.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    QRCodeView(text: messenger.myInvitation.qrString)
                        .frame(maxWidth: 300)
                    Text("Después, escanea tú el suyo: ambos debéis añadiros.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    QRScannerView { code in
                        guard let inv = Invitation(qrString: code) else { invalid = true; return false }
                        scanned = inv
                        return true
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .frame(maxHeight: 420)
                    if invalid {
                        Text("Ese código no es una invitación de Sigilo.").foregroundStyle(.red).font(.footnote)
                    }
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Añadir contacto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
            }
            .sheet(item: Binding(get: { scanned.map(ScannedBox.init) }, set: { scanned = $0?.invitation })) { box in
                ConfirmContactView(invitation: box.invitation) { dismiss() }
            }
        }
    }
}

private struct ScannedBox: Identifiable {
    let invitation: Invitation
    var id: Data { invitation.key }
}

private struct ConfirmContactView: View {
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    let invitation: Invitation
    let onDone: () -> Void
    @State private var name: String = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Nombre") {
                    TextField("Nombre", text: $name)
                }
                Section {
                    Text(SafetyNumber.compute(messenger.identity.publicKey, invitation.key))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                } header: {
                    Text("Número de seguridad")
                } footer: {
                    Text("Comprobad que en ambos teléfonos aparece exactamente el mismo número. Si coincide, nadie puede interponerse en vuestra conversación.")
                }
                if let error { Text(error).foregroundStyle(.red) }
                Section {
                    Button("Coincide: añadir como verificado") { save(verified: true) }
                    Button("Añadir sin verificar") { save(verified: false) }.foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Nuevo contacto")
            .onAppear { name = invitation.name }
        }
    }

    private func save(verified: Bool) {
        do {
            let contact = try messenger.addContact(invitation, verified: verified)
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty, trimmed != contact.name {
                messenger.rename(contact, to: trimmed)
            }
            Task { await messenger.sync() }
            dismiss()
            onDone()
        } catch {
            self.error = "No se pudo añadir: el código no es válido."
        }
    }
}
