import Foundation
import CryptoKit

/// Cifrado por bloques de archivos grandes (vídeos, audios, fotos) con ChaCha20-Poly1305.
///
/// - Cada adjunto usa una clave aleatoria de 256 bits que viaja dentro del mensaje
///   cifrado con Double Ratchet; el servidor solo almacena el archivo cifrado.
/// - Bloques de 64 KiB: no hace falta cargar el vídeo entero en memoria.
/// - El nonce y los datos asociados incluyen el índice del bloque y una marca de "último
///   bloque", así que reordenar, duplicar o truncar el archivo se detecta.
enum FileCipher {
    static let chunkSize = 64 * 1024
    private static let magic = Data("SGF1".utf8)
    private static let overhead = 12 + 16

    static func newKey() -> Data { SymmetricKey(size: .bits256).data }

    /// Cifra `source` en `destination` y devuelve el SHA-256 del archivo cifrado.
    @discardableResult
    static func encrypt(file source: URL, to destination: URL, key: Data) throws -> Data {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        FileManager.default.createFile(atPath: destination.path, contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.complete])
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var hasher = SHA256()
        let symmetric = SymmetricKey(data: key)
        output.write(magic); hasher.update(data: magic)

        var index: UInt64 = 0
        var current = try input.read(upToCount: chunkSize) ?? Data()
        while true {
            let next = try input.read(upToCount: chunkSize) ?? Data()
            let isFinal = next.isEmpty
            let box = try ChaChaPoly.seal(current, using: symmetric,
                                          nonce: nonce(index),
                                          authenticating: ad(index, final: isFinal))
            output.write(box.combined); hasher.update(data: box.combined)
            if isFinal { break }
            current = next
            index += 1
        }
        return Data(hasher.finalize())
    }

    static func digest(of file: URL) throws -> Data {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hasher = SHA256()
        while let block = try input.read(upToCount: 1 << 20), !block.isEmpty { hasher.update(data: block) }
        return Data(hasher.finalize())
    }

    /// Descifra todo el archivo en memoria (fotos y audios).
    static func decrypt(file source: URL, key: Data) throws -> Data {
        var out = Data()
        try decryptChunks(file: source, key: key) { out.append($0) }
        return out
    }

    /// Descifra a un archivo (vídeos, que AVPlayer necesita en disco).
    static func decrypt(file source: URL, to destination: URL, key: Data) throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.complete])
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        do {
            try decryptChunks(file: source, key: key) { output.write($0) }
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func decryptChunks(file source: URL, key: Data, sink: (Data) -> Void) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard try input.read(upToCount: magic.count) == magic else { throw SigiloCryptoError.invalidMessage }

        let symmetric = SymmetricKey(data: key)
        let sealedChunk = chunkSize + overhead
        var index: UInt64 = 0
        guard var current = try input.read(upToCount: sealedChunk), !current.isEmpty else {
            throw SigiloCryptoError.fileTruncated
        }
        while true {
            let next = try input.read(upToCount: sealedChunk) ?? Data()
            let isFinal = next.isEmpty
            do {
                let box = try ChaChaPoly.SealedBox(combined: current)
                guard Data(box.nonce) == Data(nonce(index)) else {
                    throw SigiloCryptoError.invalidMessage
                }
                sink(try ChaChaPoly.open(box, using: symmetric, authenticating: ad(index, final: isFinal)))
            } catch {
                throw isFinal ? SigiloCryptoError.fileTruncated : SigiloCryptoError.decryptionFailed
            }
            if isFinal { return }
            current = next
            index += 1
        }
    }

    private static func nonce(_ index: UInt64) -> ChaChaPoly.Nonce {
        try! ChaChaPoly.Nonce(data: Data(count: 4) + Data(uint64BE: index))
    }

    private static func ad(_ index: UInt64, final: Bool) -> Data {
        Data("Sigilo-File-v1".utf8) + Data(uint64BE: index) + Data([final ? 1 : 0])
    }
}
