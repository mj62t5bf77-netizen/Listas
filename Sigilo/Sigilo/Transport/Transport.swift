import Foundation
import CloudKit

struct IncomingEnvelope {
    let id: String
    let data: Data
    /// Archivo cifrado adjunto (ya descargado), si lo hay.
    let attachmentFile: URL?
}

/// Canal de transporte. Solo mueve bytes cifrados: nunca ve texto, claves ni remitentes.
/// Se puede sustituir por un servidor propio implementando este protocolo.
protocol MessageTransport {
    func send(envelope: Data, attachment: URL?, to address: String) async throws -> String
    func fetch(for address: String) async throws -> [IncomingEnvelope]
    func delete(ids: [String]) async throws
    func subscribe(address: String) async throws
}

/// Transporte sobre la base de datos pública de CloudKit.
///
/// No hace falta mantener ningún servidor: Apple almacena los sobres cifrados hasta
/// que el destinatario los descarga y el emisor los borra al recibir el acuse de entrega.
final class CloudKitTransport: MessageTransport {
    static let recordType = "Envelope"
    private let database: CKDatabase

    init(containerIdentifier: String = AppConfig.cloudKitContainer) {
        database = CKContainer(identifier: containerIdentifier).publicCloudDatabase
    }

    func send(envelope: Data, attachment: URL?, to address: String) async throws -> String {
        let record = CKRecord(recordType: Self.recordType)
        record["recipient"] = address as CKRecordValue
        record["payload"] = envelope as CKRecordValue
        if let attachment {
            record["attachment"] = CKAsset(fileURL: attachment)
        }
        let saved = try await database.save(record)
        return saved.recordID.recordName
    }

    func fetch(for address: String) async throws -> [IncomingEnvelope] {
        let query = CKQuery(recordType: Self.recordType,
                            predicate: NSPredicate(format: "recipient == %@", address))
        var results: [IncomingEnvelope] = []
        var cursor: CKQueryOperation.Cursor?

        let first = try await database.records(matching: query, resultsLimit: 100)
        results += collect(first.matchResults)
        cursor = first.queryCursor
        while let c = cursor {
            let page = try await database.records(continuingMatchFrom: c, resultsLimit: 100)
            results += collect(page.matchResults)
            cursor = page.queryCursor
        }
        return results
    }

    private func collect(_ matches: [(CKRecord.ID, Result<CKRecord, Error>)]) -> [IncomingEnvelope] {
        matches.compactMap { _, result in
            guard let record = try? result.get(),
                  let payload = record["payload"] as? Data else { return nil }
            let asset = record["attachment"] as? CKAsset
            return IncomingEnvelope(id: record.recordID.recordName, data: payload, attachmentFile: asset?.fileURL)
        }
    }

    func delete(ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        _ = try await database.modifyRecords(saving: [], deleting: ids.map { CKRecord.ID(recordName: $0) })
    }

    func subscribe(address: String) async throws {
        let subscriptionID = "inbox-\(address.prefix(32))"
        if (try? await database.subscription(for: subscriptionID)) != nil { return }

        let subscription = CKQuerySubscription(
            recordType: Self.recordType,
            predicate: NSPredicate(format: "recipient == %@", address),
            subscriptionID: subscriptionID,
            options: [.firesOnRecordCreation]
        )
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        // Texto genérico: la notificación nunca contiene el mensaje ni el remitente.
        info.alertBody = "Tienes un mensaje nuevo"
        info.soundName = "default"
        subscription.notificationInfo = info
        _ = try await database.save(subscription)
    }
}

enum AppConfig {
    /// Cámbialo por tu propio contenedor (Signing & Capabilities → iCloud).
    static let cloudKitContainer = "iCloud.com.example.sigilo"
    static let maxAttachmentBytes = 100 * 1024 * 1024
}
