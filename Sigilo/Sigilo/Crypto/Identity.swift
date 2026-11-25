import Foundation
import CryptoKit

/// Identidad criptográfica del dispositivo: un par de claves X25519 generado localmente.
/// La clave privada nunca sale del Llavero de este iPhone.
struct Identity {
    let privateKey: Curve25519.KeyAgreement.PrivateKey

    var publicKey: Data { privateKey.publicKey.rawRepresentation }
    var address: String { Identity.address(for: publicKey) }

    private static let keychainAccount = "identity.x25519"

    /// Dirección del buzón: SHA-256 de la clave pública. No revela la clave en sí.
    static func address(for publicKey: Data) -> String {
        Data(SHA256.hash(data: Data("Sigilo-Address-v1".utf8) + publicKey)).hex
    }

    static func loadOrCreate() throws -> Identity {
        if let raw = Keychain.get(keychainAccount) {
            return Identity(privateKey: try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw))
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        try Keychain.set(key.rawRepresentation, for: keychainAccount)
        return Identity(privateKey: key)
    }
}

/// "Número de seguridad" al estilo Signal: 60 dígitos que ambas personas comparan
/// en persona (o por una llamada) para descartar un ataque de intermediario.
enum SafetyNumber {
    private static let iterations = 5200

    static func compute(_ a: Data, _ b: Data) -> String {
        let parts = [fingerprint(a), fingerprint(b)].sorted()
        return parts.joined(separator: " ")
    }

    /// 30 dígitos (6 grupos de 5) derivados de una clave pública.
    private static func fingerprint(_ key: Data) -> String {
        var hash = Data("Sigilo-Fingerprint-v1".utf8) + key
        for _ in 0..<iterations {
            hash = Data(SHA512.hash(data: hash + key))
        }
        var groups: [String] = []
        for i in 0..<6 {
            let chunk = hash[(i * 5)..<(i * 5 + 5)]
            let value = chunk.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } % 100_000
            groups.append(String(format: "%05llu", value))
        }
        return groups.joined(separator: " ")
    }
}
