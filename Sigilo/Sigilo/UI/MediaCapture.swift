import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

/// Vídeo elegido en la fototeca, copiado a un temporal protegido.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = MediaVault.tempDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}

enum MediaImport {
    enum ImportError: LocalizedError {
        case unreadable, exportFailed
        var errorDescription: String? {
            switch self {
            case .unreadable: return "No se pudo leer el archivo."
            case .exportFailed: return "No se pudo preparar el vídeo."
            }
        }
    }

    /// Recodifica la foto: elimina EXIF, ubicación GPS y modelo del teléfono, y limita el tamaño.
    static func prepareImage(_ data: Data, maxDimension: CGFloat = 2560) throws -> URL {
        guard let image = UIImage(data: data) else { throw ImportError.unreadable }
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let clean = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = clean.jpegData(compressionQuality: 0.85) else { throw ImportError.unreadable }
        let url = MediaVault.tempDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        try jpeg.write(to: url, options: [.completeFileProtection])
        return url
    }

    /// Exporta el vídeo a MP4 eliminando metadatos sensibles (ubicación, dispositivo).
    static func prepareVideo(_ source: URL) async throws -> (url: URL, duration: Double) {
        defer { try? FileManager.default.removeItem(at: source) }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else {
            throw ImportError.exportFailed
        }
        let output = MediaVault.tempDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        export.outputURL = output
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        export.metadataItemFilter = .forSharing()
        export.metadata = []

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            export.exportAsynchronously {
                if export.status == .completed {
                    cont.resume()
                } else {
                    cont.resume(throwing: export.error ?? ImportError.exportFailed)
                }
            }
        }
        return (output, duration)
    }
}

/// Grabación de notas de voz (AAC, mono).
@MainActor
final class AudioRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: TimeInterval = 0
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var fileURL: URL?

    func start() async -> Bool {
        guard await AVAudioApplication.requestRecordPermission() else { return false }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = MediaVault.tempDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            guard rec.record() else { return false }
            recorder = rec
            fileURL = url
            elapsed = 0
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.elapsed = self?.recorder?.currentTime ?? 0 }
            }
            return true
        } catch {
            return false
        }
    }

    func stop() -> (url: URL, duration: Double)? {
        guard let rec = recorder, let url = fileURL else { return nil }
        let duration = rec.currentTime
        rec.stop()
        reset()
        return duration >= 0.5 ? (url, duration) : nil
    }

    func cancel() {
        recorder?.stop()
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        reset()
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        recorder = nil
        fileURL = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
