import Foundation
import CryptoKit

/// "Remitente sellado": la capa exterior del sobre oculta quién envía el mensaje.
/// El servidor (CloudKit) solo ve un buzón de destino y bytes opacos.
///
/// Formato: versión(1) ‖ clave efímera(32) ‖ ChaCha20-Poly1305(clave del remitente ‖ mensaje del trinquete)
enum SealedEnvelope {
    static let version: UInt8 = 1

    static func seal(_ inner: Data, from sender: Data, to recipient: Data) throws -> Data {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ephPub = ephemeral.publicKey.rawRepresentation
        let key = try derive(KDF.dh(ephemeral, recipient), ephPub: ephPub, recipient: recipient)
        let box = try ChaChaPoly.seal(sender + inner, using: key, authenticating: Data([version]) + ephPub)
        return Data([version]) + ephPub + box.combined
    }

    static func open(_ envelope: Data, with identity: Curve25519.KeyAgreement.PrivateKey) throws -> (sender: Data, inner: Data) {
        let envelope = Data(envelope)
        guard envelope.count > 1 + 32 + 28 + 32, envelope[0] == version else { throw SigiloCryptoError.invalidMessage }
        let ephPub = Data(envelope[1..<33])
        let recipient = identity.publicKey.rawRepresentation
        let key = try derive(KDF.dh(identity, ephPub), ephPub: ephPub, recipient: recipient)
        do {
            let box = try ChaChaPoly.SealedBox(combined: envelope[33...])
            let plain = try ChaChaPoly.open(box, using: key, authenticating: Data([version]) + ephPub)
            return (Data(plain.prefix(32)), Data(plain.dropFirst(32)))
        } catch {
            throw SigiloCryptoError.decryptionFailed
        }
    }

    private static func derive(_ shared: Data, ephPub: Data, recipient: Data) -> SymmetricKey {
        SymmetricKey(data: KDF.hkdf(shared, salt: ephPub + recipient, info: "Sigilo-Sealed-v1", count: 32))
    }
}
