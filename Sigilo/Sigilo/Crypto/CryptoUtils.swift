import Foundation
import CryptoKit

enum SigiloCryptoError: Error, Equatable {
    case invalidKey
    case invalidMessage
    case decryptionFailed
    case tooManySkippedMessages
    case duplicateOrExpiredMessage
    case unknownSender
    case digestMismatch
    case fileTruncated
}

extension SymmetricKey {
    var data: Data { withUnsafeBytes { Data($0) } }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    init(uint32BE value: UInt32) {
        var v = value.bigEndian
        self = Swift.withUnsafeBytes(of: &v) { Data($0) }
    }

    init(uint64BE value: UInt64) {
        var v = value.bigEndian
        self = Swift.withUnsafeBytes(of: &v) { Data($0) }
    }

    func uint32BE(at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for i in 0..<4 { value = (value << 8) | UInt32(self[self.startIndex + offset + i]) }
        return value
    }

    static func randomBytes(_ count: Int) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).data
    }

    /// Relleno ISO/IEC 7816-4 hasta múltiplo de `block` para ocultar la longitud real del mensaje.
    func padded(toMultipleOf block: Int = 256) -> Data {
        var out = self
        out.append(0x80)
        let remainder = out.count % block
        if remainder != 0 { out.append(Data(count: block - remainder)) }
        return out
    }

    func unpadded() throws -> Data {
        guard let idx = self.lastIndex(where: { $0 != 0 }), self[idx] == 0x80 else {
            throw SigiloCryptoError.invalidMessage
        }
        return self[self.startIndex..<idx]
    }
}

enum KDF {
    /// HKDF-SHA256.
    static func hkdf(_ ikm: Data, salt: Data, info: String, count: Int) -> Data {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: count
        ).data
    }

    static func hmac(_ key: Data, _ message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }

    static func dh(_ priv: Curve25519.KeyAgreement.PrivateKey, _ pub: Data) throws -> Data {
        guard let pk = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub) else {
            throw SigiloCryptoError.invalidKey
        }
        let secret = try priv.sharedSecretFromKeyAgreement(with: pk)
        let out = secret.withUnsafeBytes { Data($0) }
        // Rechaza claves de orden pequeño (resultado todo ceros).
        guard out.contains(where: { $0 != 0 }) else { throw SigiloCryptoError.invalidKey }
        return out
    }
}
