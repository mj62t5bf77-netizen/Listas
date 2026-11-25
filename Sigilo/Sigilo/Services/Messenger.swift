import Foundation
import CryptoKit

/// Orquesta identidad, sesiones cifradas, almacenamiento local y transporte.
@MainActor
final class Messenger: ObservableObject {
    @Published private(set) var db: AppDatabase
    @Published var lastError: String?
    @Published private(set) var isSyncing = false

    private(set) var identity: Identity
    private var store: SecureStore
    private let transport: MessageTransport

    init(transport: MessageTransport = CloudKitTransport()) throws {
        self.transport = transport
        identity = try Identity.loadOrCreate()
        store = try SecureStore()
        db = (try? store.load()) ?? AppDatabase()
        MediaVault.purgeTemporaryPlaintext()
    }

    // MARK: - Consultas

    var contacts: [Contact] {
        db.contacts.sorted { lastActivity($0) > lastActivity($1) }
    }

    func messages(for contact: Contact) -> [ChatMessage] {
        (db.messages[contact.id] ?? []).sorted { $0.sentAt < $1.sentAt }
    }

    func lastMessage(for contact: Contact) -> ChatMessage? { messages(for: contact).last }

    private func lastActivity(_ c: Contact) -> Date { lastMessage(for: c)?.sentAt ?? c.addedAt }

    var myInvitation: Invitation { Invitation(name: db.displayName, key: identity.publicKey) }

    func safetyNumber(with contact: Contact) -> String {
        SafetyNumber.compute(identity.publicKey, contact.publicKey)
    }

    // MARK: - Perfil y contactos

    func setDisplayName(_ name: String) {
        db.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        persist()
        Task { try? await transport.subscribe(address: identity.address) }
    }

    @discardableResult
    func addContact(_ invitation: Invitation, verified: Bool) throws -> Contact {
        guard invitation.key != identity.publicKey else { throw SigiloCryptoError.invalidKey }
        _ = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: invitation.key)
        if let idx = db.contacts.firstIndex(where: { $0.publicKey == invitation.key }) {
            db.contacts[idx].verified = db.contacts[idx].verified || verified
            persist()
            return db.contacts[idx]
        }
        let name = invitation.name.isEmpty ? "Contacto" : invitation.name
        let contact = Contact(name: name, publicKey: invitation.key, verified: verified)
        db.contacts.append(contact)
        persist()
        return contact
    }

    func setVerified(_ contact: Contact, _ verified: Bool) {
        guard let idx = db.contacts.firstIndex(where: { $0.id == contact.id }) else { return }
        db.contacts[idx].verified = verified
        persist()
    }

    func rename(_ contact: Contact, to name: String) {
        guard let idx = db.contacts.firstIndex(where: { $0.id == contact.id }) else { return }
        db.contacts[idx].name = name
        persist()
    }

    func deleteContact(_ contact: Contact) {
        for msg in db.messages[contact.id] ?? [] {
            if let file = msg.attachment?.vaultFile { try? FileManager.default.removeItem(at: MediaVault.url(for: file)) }
        }
        db.messages[contact.id] = nil
        db.sessions[contact.id] = nil
        db.contacts.removeAll { $0.id == contact.id }
        persist()
    }

    /// Borra identidad, claves, mensajes y adjuntos de este dispositivo.
    func wipeEverything() {
        Keychain.deleteAll()
        MediaVault.wipeAll()
        do {
            identity = try Identity.loadOrCreate()
            store = try SecureStore()
        } catch {
            lastError = "No se pudo reiniciar: \(error.localizedDescription)"
        }
        db = AppDatabase()
    }

    // MARK: - Envío

    func sendText(_ text: String, to contact: Contact) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let message = ChatMessage(id: UUID(), contactID: contact.id, outgoing: true, sentAt: .now,
                                  kind: .text, text: trimmed, status: .sending)
        upsert(message)
        await deliver(message, to: contact)
    }

    /// `plainFile` es un temporal en claro que se borra en cuanto se cifra.
    func sendAttachment(_ plainFile: URL, kind: MessageKind, mime: String, duration: Double? = nil,
                        to contact: Contact) async {
        defer { try? FileManager.default.removeItem(at: plainFile) }
        do {
            let size = (try plainFile.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= AppConfig.maxAttachmentBytes else {
                lastError = "El archivo supera el límite de \(AppConfig.maxAttachmentBytes / 1_048_576) MB."
                return
            }
            let key = FileCipher.newKey()
            let vault = MediaVault.newFileURL()
            let digest = try await Task.detached(priority: .userInitiated) {
                try FileCipher.encrypt(file: plainFile, to: vault, key: key)
            }.value
            let attachment = StoredAttachment(vaultFile: vault.lastPathComponent, key: key, digest: digest,
                                              mime: mime, size: size, duration: duration)
            let message = ChatMessage(id: UUID(), contactID: contact.id, outgoing: true, sentAt: .now,
                                      kind: kind, attachment: attachment, status: .sending)
            upsert(message)
            await deliver(message, to: contact)
        } catch {
            lastError = "No se pudo cifrar el adjunto: \(error.localizedDescription)"
        }
    }

    func retry(_ message: ChatMessage) async {
        guard message.outgoing, message.status == .failed,
              let contact = db.contacts.first(where: { $0.id == message.contactID }) else { return }
        var m = message
        m.status = .sending
        upsert(m)
        await deliver(m, to: contact)
    }

    private func deliver(_ message: ChatMessage, to contact: Contact) async {
        var msg = message
        do {
            let envelope: Data
            if let pending = msg.pendingEnvelope {
                envelope = pending   // reintento: mismo sobre, no se gasta otra clave
            } else {
                envelope = try seal(wirePayload(for: msg), for: contact)
                msg.pendingEnvelope = envelope
                upsert(msg)
            }
            let fileURL = msg.attachment.map { MediaVault.url(for: $0.vaultFile) }
            msg.remoteID = try await transport.send(envelope: envelope, attachment: fileURL, to: contact.id)
            msg.status = .sent
            msg.pendingEnvelope = nil
        } catch {
            msg.status = .failed
            lastError = Messenger.describe(error)
        }
        upsert(msg)
    }

    private func wirePayload(for msg: ChatMessage) -> WirePayload {
        let kind = WirePayload.Kind(rawValue: msg.kind.rawValue) ?? .text
        let att = msg.attachment.map {
            WirePayload.Attachment(key: $0.key, digest: $0.digest, mime: $0.mime, size: $0.size, duration: $0.duration)
        }
        return WirePayload(id: msg.id, sentAt: msg.sentAt, kind: kind, text: msg.text, attachment: att)
    }

    private func seal(_ payload: WirePayload, for contact: Contact) throws -> Data {
        var session = try db.sessions[contact.id]
            ?? RatchetSession(identity: identity.privateKey, peerIdentity: contact.publicKey)
        let plain = try JSONEncoder().encode(payload).padded()
        let inner = try session.encrypt(plain)
        db.sessions[contact.id] = session
        persist()   // el estado del trinquete se guarda ANTES de que el sobre salga del teléfono
        return try SealedEnvelope.seal(inner, from: identity.publicKey, to: contact.publicKey)
    }

    // MARK: - Recepción

    func sync() async {
        guard !isSyncing, !db.displayName.isEmpty else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let envelopes = try await transport.fetch(for: identity.address)
            var receipts: [String: [UUID]] = [:]
            var toDelete: [String] = []

            for env in envelopes where !db.processedEnvelopes.contains(env.id) {
                db.processedEnvelopes.insert(env.id)
                let opened: (Contact, WirePayload, StoredAttachment?)
                do {
                    opened = try open(env)
                } catch SigiloCryptoError.unknownSender {
                    // Aún no has escaneado su QR: se reintentará cuando lo añadas.
                    db.processedEnvelopes.remove(env.id)
                    continue
                } catch {
                    continue   // falsificado, repetido o corrupto: se descarta
                }
                let (contact, payload, attachment) = opened

                switch payload.kind {
                case .receipt:
                    for id in payload.receiptFor ?? [] {
                        if var m = db.messages[contact.id]?.first(where: { $0.id == id && $0.outgoing }) {
                            m.status = .delivered
                            if let rid = m.remoteID { toDelete.append(rid) }
                            m.remoteID = nil
                            upsert(m)
                        }
                    }
                default:
                    guard db.messages[contact.id]?.contains(where: { $0.id == payload.id }) != true else { continue }
                    let kind = MessageKind(rawValue: payload.kind.rawValue) ?? .text
                    let message = ChatMessage(id: payload.id, contactID: contact.id, outgoing: false,
                                              sentAt: min(payload.sentAt, .now), kind: kind,
                                              text: payload.text.map { String($0.prefix(20_000)) },
                                              attachment: attachment, status: .received)
                    upsert(message)
                    receipts[contact.id, default: []].append(payload.id)
                }
            }

            // Olvida los sobres que ya no existen en el servidor.
            db.processedEnvelopes.formIntersection(envelopes.map(\.id))
            persist()

            for (contactID, ids) in receipts {
                guard let contact = db.contacts.first(where: { $0.id == contactID }) else { continue }
                let receipt = WirePayload(id: UUID(), sentAt: .now, kind: .receipt, receiptFor: ids)
                if let envelope = try? seal(receipt, for: contact),
                   let rid = try? await transport.send(envelope: envelope, attachment: nil, to: contact.id) {
                    db.receiptRecords[rid] = .now
                }
            }

            // Los acuses propios se borran tras 7 días (para entonces el otro ya los habrá leído).
            let week = Date.now.addingTimeInterval(-7 * 86_400)
            let oldReceipts = db.receiptRecords.filter { $0.value < week }.map(\.key)
            toDelete += oldReceipts
            try? await transport.delete(ids: toDelete)
            oldReceipts.forEach { db.receiptRecords[$0] = nil }
            persist()
            lastError = nil
        } catch {
            lastError = Messenger.describe(error)
        }
    }

    private func open(_ env: IncomingEnvelope) throws -> (Contact, WirePayload, StoredAttachment?) {
        let (sender, inner) = try SealedEnvelope.open(env.data, with: identity.privateKey)
        // Solo se aceptan mensajes de contactos añadidos por QR.
        guard let contact = db.contacts.first(where: { $0.publicKey == sender }) else {
            throw SigiloCryptoError.unknownSender
        }
        var session = try db.sessions[contact.id]
            ?? RatchetSession(identity: identity.privateKey, peerIdentity: contact.publicKey)
        let plain = try session.decrypt(inner).unpadded()
        let payload = try JSONDecoder().decode(WirePayload.self, from: plain)

        var stored: StoredAttachment?
        if let att = payload.attachment {
            guard let file = env.attachmentFile, att.size <= AppConfig.maxAttachmentBytes,
                  att.key.count == 32 else { throw SigiloCryptoError.invalidMessage }
            guard try FileCipher.digest(of: file) == att.digest else { throw SigiloCryptoError.digestMismatch }
            let dest = MediaVault.newFileURL()
            try FileManager.default.copyItem(at: file, to: dest)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dest.path)
            stored = StoredAttachment(vaultFile: dest.lastPathComponent, key: att.key, digest: att.digest,
                                      mime: att.mime, size: att.size, duration: att.duration)
        }
        db.sessions[contact.id] = session   // solo se confirma si todo fue auténtico
        return (contact, payload, stored)
    }

    // MARK: - Utilidades

    private func upsert(_ message: ChatMessage) {
        var list = db.messages[message.contactID] ?? []
        if let idx = list.firstIndex(where: { $0.id == message.id }) {
            list[idx] = message
        } else {
            list.append(message)
        }
        db.messages[message.contactID] = list
        persist()
    }

    private func persist() {
        do { try store.save(db) } catch { lastError = "Error al guardar: \(error.localizedDescription)" }
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == "CKErrorDomain" {
            switch ns.code {
            case 9: return "Inicia sesión en iCloud en Ajustes para enviar y recibir mensajes."
            case 3, 4: return "Sin conexión. Se reintentará."
            default: return "Error de iCloud (\(ns.code))."
            }
        }
        return error.localizedDescription
    }
}
