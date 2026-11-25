import Foundation

struct Contact: Codable, Identifiable, Hashable {
    /// Dirección del buzón (hash de la clave pública).
    var id: String { Identity.address(for: publicKey) }
    var name: String
    let publicKey: Data
    /// La persona confirmó que el número de seguridad coincide.
    var verified: Bool
    var addedAt: Date = .now
}

enum MessageKind: String, Codable {
    case text, image, video, audio
}

enum MessageStatus: String, Codable {
    case sending, sent, delivered, failed, received
}

struct StoredAttachment: Codable, Hashable {
    /// Nombre del archivo cifrado dentro de la bóveda local.
    let vaultFile: String
    let key: Data
    let digest: Data
    let mime: String
    let size: Int
    var duration: Double?
}

struct ChatMessage: Codable, Identifiable, Hashable {
    let id: UUID
    let contactID: String
    let outgoing: Bool
    let sentAt: Date
    let kind: MessageKind
    var text: String?
    var attachment: StoredAttachment?
    var status: MessageStatus
    /// Identificador del registro en el servidor (solo mensajes enviados), para borrarlo tras el acuse.
    var remoteID: String?
    /// Sobre ya cifrado pendiente de reintento (nunca texto en claro).
    var pendingEnvelope: Data?
}

// MARK: - Contenido que viaja cifrado dentro del trinquete

struct WirePayload: Codable {
    enum Kind: String, Codable { case text, image, video, audio, receipt }

    struct Attachment: Codable {
        let key: Data
        let digest: Data
        let mime: String
        let size: Int
        let duration: Double?
    }

    let id: UUID
    let sentAt: Date
    let kind: Kind
    var text: String?
    var attachment: Attachment?
    var receiptFor: [UUID]?
}

// MARK: - Invitación por QR

struct Invitation: Codable {
    static let prefix = "sigilo:1:"
    let name: String
    let key: Data

    var qrString: String {
        let json = (try? JSONEncoder().encode(self)) ?? Data()
        return Invitation.prefix + json.base64EncodedString()
    }

    init(name: String, key: Data) {
        self.name = name
        self.key = key
    }

    init?(qrString: String) {
        guard qrString.hasPrefix(Invitation.prefix),
              let data = Data(base64Encoded: String(qrString.dropFirst(Invitation.prefix.count))),
              let inv = try? JSONDecoder().decode(Invitation.self, from: data),
              inv.key.count == 32
        else { return nil }
        self.name = String(inv.name.prefix(60))
        self.key = inv.key
    }
}
