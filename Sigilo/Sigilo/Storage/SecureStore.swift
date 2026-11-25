import Foundation
import CryptoKit

/// Base de datos local cifrada.
///
/// Todo (contactos, mensajes, estado de las sesiones) se guarda en un único archivo
/// cifrado con ChaCha20-Poly1305 usando una clave que vive solo en el Llavero.
/// Además el archivo lleva Protección de Datos de iOS, por lo que con el teléfono
/// bloqueado tras un reinicio no es legible ni siquiera con acceso físico al disco.
struct AppDatabase: Codable {
    var displayName: String = ""
    var contacts: [Contact] = []
    var messages: [String: [ChatMessage]] = [:]
    var sessions: [String: RatchetSession] = [:]
    /// Sobres ya procesados (evita reprocesar mientras el emisor no los borre).
    var processedEnvelopes: Set<String> = []
    /// Acuses de entrega enviados por mí (se borran del servidor pasados unos días).
    var receiptRecords: [String: Date] = [:]
}

final class SecureStore {
    private let fileURL: URL
    private let key: SymmetricKey
    private static let keyAccount = "database.key"

    init(directory: URL = SecureStore.defaultDirectory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var dir = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)

        fileURL = directory.appendingPathComponent("db.sigilo")
        if let raw = Keychain.get(Self.keyAccount) {
            key = SymmetricKey(data: raw)
        } else {
            let fresh = SymmetricKey(size: .bits256)
            try Keychain.set(fresh.data, for: Self.keyAccount)
            key = fresh
        }
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sigilo", isDirectory: true)
    }

    func load() throws -> AppDatabase {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return AppDatabase() }
        let sealed = try Data(contentsOf: fileURL)
        let box = try ChaChaPoly.SealedBox(combined: sealed)
        let plain = try ChaChaPoly.open(box, using: key, authenticating: Data("Sigilo-DB-v1".utf8))
        return try JSONDecoder().decode(AppDatabase.self, from: plain)
    }

    func save(_ db: AppDatabase) throws {
        let plain = try JSONEncoder().encode(db)
        let box = try ChaChaPoly.seal(plain, using: key, authenticating: Data("Sigilo-DB-v1".utf8))
        try box.combined.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Bóveda de adjuntos: guarda los archivos *ya cifrados* con su clave individual.
/// Para mostrarlos se descifran en memoria (fotos, audio) o en un temporal que se borra (vídeo).
enum MediaVault {
    static var directory: URL {
        let dir = SecureStore.defaultDirectory.appendingPathComponent("vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var tempDirectory: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sigilo-plain", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }

    static func url(for name: String) -> URL { directory.appendingPathComponent(name) }

    static func newFileURL() -> URL { url(for: UUID().uuidString + ".enc") }

    /// Borra cualquier copia descifrada que haya quedado (se llama al arrancar y al bloquear).
    static func purgeTemporaryPlaintext() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory
            .appendingPathComponent("sigilo-plain", isDirectory: true))
    }

    static func wipeAll() {
        try? FileManager.default.removeItem(at: SecureStore.defaultDirectory)
        purgeTemporaryPlaintext()
    }
}
