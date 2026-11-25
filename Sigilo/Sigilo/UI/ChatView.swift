import SwiftUI
import PhotosUI

struct ChatView: View {
    @EnvironmentObject private var messenger: Messenger
    let contact: Contact

    @State private var draft = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var preparing = false
    @State private var showInfo = false
    @StateObject private var recorder = AudioRecorder()

    private var current: Contact { messenger.db.contacts.first { $0.id == contact.id } ?? contact }

    var body: some View {
        VStack(spacing: 0) {
            if !current.verified {
                Button { showInfo = true } label: {
                    Label("Contacto sin verificar. Toca para comparar el número de seguridad.",
                          systemImage: "exclamationmark.shield")
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(.orange.opacity(0.15))
                }
                .buttonStyle(.plain)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        Label("Mensajes cifrados de extremo a extremo", systemImage: "lock.fill")
                            .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                        ForEach(messenger.messages(for: contact)) { message in
                            MessageBubble(message: message) {
                                Task { await messenger.retry(message) }
                            }
                            .id(message.id)
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messenger.messages(for: contact).last?.id) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
                }
                .onAppear {
                    if let id = messenger.messages(for: contact).last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            inputBar
        }
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { showInfo = true } label: {
                Image(systemName: current.verified ? "checkmark.shield.fill" : "shield")
            }
        }
        .sheet(isPresented: $showInfo) { ContactInfoView(contact: current) }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            Task { await sendPicked(item) }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if recorder.isRecording {
                Button(role: .destructive) { recorder.cancel() } label: {
                    Image(systemName: "trash").font(.title3)
                }
                HStack {
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text("Grabando \(EncryptedVideoView.format(recorder.elapsed))").monospacedDigit()
                    Spacer()
                }
                .padding(10)
                .background(.thinMaterial, in: Capsule())
                Button {
                    if let clip = recorder.stop() {
                        Task { await messenger.sendAttachment(clip.url, kind: .audio, mime: "audio/mp4", duration: clip.duration, to: contact) }
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
            } else {
                PhotosPicker(selection: $pickerItem, matching: .any(of: [.images, .videos]),
                             preferredItemEncoding: .compatible) {
                    Image(systemName: preparing ? "hourglass" : "photo.on.rectangle").font(.title3)
                }
                .disabled(preparing)
                TextField("Mensaje", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        Task { _ = await recorder.start() }
                    } label: {
                        Image(systemName: "mic.fill").font(.title3)
                    }
                } else {
                    Button {
                        let text = draft
                        draft = ""
                        Task { await messenger.sendText(text, to: contact) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func sendPicked(_ item: PhotosPickerItem) async {
        preparing = true
        defer { preparing = false }
        do {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { return }
                let (url, duration) = try await MediaImport.prepareVideo(movie.url)
                await messenger.sendAttachment(url, kind: .video, mime: "video/mp4", duration: duration, to: contact)
            } else {
                guard let data = try await item.loadTransferable(type: Data.self) else { return }
                let url = try MediaImport.prepareImage(data)
                await messenger.sendAttachment(url, kind: .image, mime: "image/jpeg", to: contact)
            }
        } catch {
            messenger.lastError = error.localizedDescription
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    let onRetry: () -> Void

    var body: some View {
        HStack {
            if message.outgoing { Spacer(minLength: 50) }
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                content
                HStack(spacing: 4) {
                    Text(message.sentAt, style: .time)
                    if message.outgoing { statusIcon }
                }
                .font(.caption2)
                .foregroundStyle(message.outgoing ? .white.opacity(0.8) : .secondary)
            }
            .padding(message.kind == .text || message.kind == .audio ? 10 : 4)
            .background(message.outgoing ? Color.accentColor : Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 18))
            .foregroundStyle(message.outgoing ? .white : .primary)
            if !message.outgoing { Spacer(minLength: 50) }
        }
        .contextMenu {
            if message.kind == .text, let text = message.text {
                Button("Copiar", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
            }
            if message.status == .failed {
                Button("Reintentar", systemImage: "arrow.clockwise", action: onRetry)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .text:
            Text(message.text ?? "")
        case .image:
            if let a = message.attachment { EncryptedImageView(attachment: a) }
        case .video:
            if let a = message.attachment { EncryptedVideoView(attachment: a) }
        case .audio:
            if let a = message.attachment {
                EncryptedAudioView(attachment: a, tint: message.outgoing ? .white : .accentColor)
            }
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch message.status {
        case .sending: Image(systemName: "clock")
        case .sent: Image(systemName: "checkmark")
        case .delivered: Image(systemName: "checkmark.circle.fill")
        case .failed:
            Button(action: onRetry) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.yellow)
            }
            .buttonStyle(.plain)
        case .received: EmptyView()
        }
    }
}

struct ContactInfoView: View {
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    let contact: Contact

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(messenger.safetyNumber(with: contact))
                        .font(.system(.title3, design: .monospaced))
                        .frame(maxWidth: .infinity)
                } header: {
                    Text("Número de seguridad")
                } footer: {
                    Text("Comparad este número en ambos teléfonos, en persona o por una llamada en la que reconozcas su voz. Si coincide, la conversación no puede ser interceptada.")
                }
                Section {
                    Toggle("Verificado", isOn: Binding(
                        get: { messenger.db.contacts.first { $0.id == contact.id }?.verified ?? false },
                        set: { messenger.setVerified(contact, $0) }
                    ))
                }
            }
            .navigationTitle(contact.name)
            .toolbar { Button("Listo") { dismiss() } }
        }
    }
}
