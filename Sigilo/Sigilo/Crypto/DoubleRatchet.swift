import Foundation
import CryptoKit

/// Implementación del algoritmo Double Ratchet (Signal) con X25519, HKDF-SHA256,
/// HMAC-SHA256 y ChaCha20-Poly1305.
///
/// Propiedades:
/// - **Secreto hacia adelante**: cada mensaje usa una clave nueva que se borra tras usarse.
///   Robar el teléfono hoy no permite leer mensajes antiguos interceptados.
/// - **Recuperación tras compromiso**: cada respuesta introduce un nuevo intercambio
///   Diffie-Hellman, de modo que una filtración temporal de estado se "cura" sola.
/// - **Anti-repetición**: una clave de mensaje solo puede usarse una vez.
///
/// Arranque de la sesión: los contactos se añaden escaneando el QR en persona, así que ambas
/// partes ya conocen la clave de identidad de la otra. De ahí se deriva un secreto común
/// (DH estático) y los roles se asignan de forma determinista (la clave pública menor es "A"),
/// de manera que cualquiera de los dos puede escribir primero sin coordinarse.
struct RatchetSession: Codable, Equatable {
    struct SkippedKey: Codable, Equatable {
        let dh: Data
        let n: UInt32
        let mk: Data
    }

    private(set) var rootKey: Data
    private(set) var dhsPrivate: Data
    private(set) var dhr: Data?
    private(set) var cks: Data?
    private(set) var ckr: Data?
    private(set) var ns: UInt32 = 0
    private(set) var nr: UInt32 = 0
    private(set) var pn: UInt32 = 0
    private(set) var skipped: [SkippedKey] = []
    /// Datos asociados fijos de la sesión (ambas identidades ordenadas).
    let associatedData: Data

    static let maxSkip: UInt32 = 1000
    static let maxStoredSkipped = 2000
    static let headerLength = 40

    // MARK: - Inicialización

    init(identity: Curve25519.KeyAgreement.PrivateKey, peerIdentity: Data) throws {
        let myPub = identity.publicKey.rawRepresentation
        guard peerIdentity.count == 32, peerIdentity != myPub else { throw SigiloCryptoError.invalidKey }

        let iAmA = myPub.lexicographicallyPrecedes(peerIdentity)
        let (first, second) = iAmA ? (myPub, peerIdentity) : (peerIdentity, myPub)
        associatedData = Data("Sigilo-v1".utf8) + first + second

        let shared = try KDF.dh(identity, peerIdentity)
        let sk = KDF.hkdf(shared, salt: Data("Sigilo-X-v1".utf8), info: "Sigilo-Session" + first.hex + second.hex, count: 64)
        let initialRoot = sk.prefix(32)
        let bChain = sk.suffix(32)

        if iAmA {
            // A: genera ya su primer par de trinquete y tiene cadena de envío.
            let dhs = Curve25519.KeyAgreement.PrivateKey()
            let (rk, ck) = RatchetSession.kdfRoot(Data(initialRoot), try KDF.dh(dhs, peerIdentity))
            rootKey = rk
            cks = ck
            dhsPrivate = dhs.rawRepresentation
            dhr = peerIdentity
            ckr = Data(bChain)          // por si B escribe antes de recibir nada de A
        } else {
            // B: su primer par de trinquete es su identidad; puede enviar por la cadena inicial.
            rootKey = Data(initialRoot)
            dhsPrivate = identity.rawRepresentation
            dhr = nil
            cks = Data(bChain)
            ckr = nil
        }
    }

    // MARK: - Cifrado

    mutating func encrypt(_ plaintext: Data) throws -> Data {
        guard let chain = cks else { throw SigiloCryptoError.invalidKey }
        let (nextChain, mk) = RatchetSession.kdfChain(chain)
        cks = nextChain

        let dhsPub = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: dhsPrivate).publicKey.rawRepresentation
        let header = dhsPub + Data(uint32BE: pn) + Data(uint32BE: ns)
        ns += 1

        let box = try ChaChaPoly.seal(plaintext, using: SymmetricKey(data: mk), authenticating: associatedData + header)
        return header + box.combined
    }

    // MARK: - Descifrado (transaccional: el estado solo cambia si el mensaje es auténtico)

    mutating func decrypt(_ message: Data) throws -> Data {
        guard message.count > RatchetSession.headerLength + 28 else { throw SigiloCryptoError.invalidMessage }
        let message = Data(message)  // índices desde 0
        let header = message.prefix(RatchetSession.headerLength)
        let dh = Data(header.prefix(32))
        let headerPN = header.uint32BE(at: 32)
        let headerN = header.uint32BE(at: 36)
        let body = message.suffix(from: RatchetSession.headerLength)

        var working = self

        if let idx = working.skipped.firstIndex(where: { $0.dh == dh && $0.n == headerN }) {
            let mk = working.skipped.remove(at: idx).mk
            let plain = try RatchetSession.open(body, mk: mk, ad: associatedData + header)
            self = working
            return plain
        }

        if dh != working.dhr {
            try working.skipMessageKeys(until: headerPN)
            try working.dhRatchet(dh)
        }
        guard headerN >= working.nr else { throw SigiloCryptoError.duplicateOrExpiredMessage }
        try working.skipMessageKeys(until: headerN)

        guard let chain = working.ckr else { throw SigiloCryptoError.decryptionFailed }
        let (nextChain, mk) = RatchetSession.kdfChain(chain)
        working.ckr = nextChain
        working.nr += 1

        let plain = try RatchetSession.open(body, mk: mk, ad: associatedData + header)
        self = working
        return plain
    }

    // MARK: - Internos

    private mutating func skipMessageKeys(until target: UInt32) throws {
        guard let chain = ckr, let currentDH = dhr else { return }
        guard target >= nr else { return }
        guard target - nr <= RatchetSession.maxSkip else { throw SigiloCryptoError.tooManySkippedMessages }
        var ck = chain
        while nr < target {
            let (next, mk) = RatchetSession.kdfChain(ck)
            skipped.append(SkippedKey(dh: currentDH, n: nr, mk: mk))
            ck = next
            nr += 1
        }
        ckr = ck
        if skipped.count > RatchetSession.maxStoredSkipped {
            skipped.removeFirst(skipped.count - RatchetSession.maxStoredSkipped)
        }
    }

    private mutating func dhRatchet(_ remote: Data) throws {
        pn = ns
        ns = 0
        nr = 0
        dhr = remote
        let current = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: dhsPrivate)
        let receiving = RatchetSession.kdfRoot(rootKey, try KDF.dh(current, remote))
        rootKey = receiving.0
        ckr = receiving.1
        let fresh = Curve25519.KeyAgreement.PrivateKey()
        dhsPrivate = fresh.rawRepresentation
        let sending = RatchetSession.kdfRoot(rootKey, try KDF.dh(fresh, remote))
        rootKey = sending.0
        cks = sending.1
    }

    private static func kdfRoot(_ rk: Data, _ dhOut: Data) -> (Data, Data) {
        let out = KDF.hkdf(dhOut, salt: rk, info: "Sigilo-Ratchet", count: 64)
        return (Data(out.prefix(32)), Data(out.suffix(32)))
    }

    private static func kdfChain(_ ck: Data) -> (next: Data, mk: Data) {
        (KDF.hmac(ck, Data([0x02])), KDF.hmac(ck, Data([0x01])))
    }

    private static func open(_ body: Data, mk: Data, ad: Data) throws -> Data {
        do {
            let box = try ChaChaPoly.SealedBox(combined: body)
            return try ChaChaPoly.open(box, using: SymmetricKey(data: mk), authenticating: ad)
        } catch {
            throw SigiloCryptoError.decryptionFailed
        }
    }
}
