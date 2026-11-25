import SwiftUI

struct ContactsView: View {
    @EnvironmentObject private var messenger: Messenger
    @State private var showAdd = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                if let error = messenger.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
                ForEach(messenger.contacts) { contact in
                    NavigationLink(value: contact) {
                        ContactRow(contact: contact, last: messenger.lastMessage(for: contact))
                    }
                }
                .onDelete { indexSet in
                    let list = messenger.contacts
                    indexSet.map { list[$0] }.forEach(messenger.deleteContact)
                }
            }
            .overlay {
                if messenger.contacts.isEmpty {
                    ContentUnavailableView {
                        Label("Sin contactos", systemImage: "person.2.slash")
                    } description: {
                        Text("Quedad en persona y escanead mutuamente vuestros códigos QR.")
                    } actions: {
                        Button("Añadir contacto") { showAdd = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Sigilo")
            .navigationDestination(for: Contact.self) { ChatView(contact: $0) }
            .refreshable { await messenger.sync() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "person.crop.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "qrcode.viewfinder") }
                }
            }
            .sheet(isPresented: $showAdd) { AddContactView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }
}

private struct ContactRow: View {
    let contact: Contact
    let last: ChatMessage?

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(.tint.opacity(0.2))
                .frame(width: 44, height: 44)
                .overlay(Text(String(contact.name.prefix(1)).uppercased()).font(.headline))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(contact.name).font(.headline)
                    if contact.verified {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).font(.caption)
                    }
                }
                Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let last {
                Text(last.sentAt, style: .time).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var preview: String {
        guard let last else { return "Sesión cifrada lista" }
        switch last.kind {
        case .text: return last.text ?? ""
        case .image: return "📷 Foto"
        case .video: return "🎬 Vídeo"
        case .audio: return "🎤 Audio"
        }
    }
}
