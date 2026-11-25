import Foundation
import AVFoundation

enum AudioIO {
    enum AudioError: LocalizedError {
        case unreadable, conversionFailed, tooShort
        var errorDescription: String? {
            switch self {
            case .unreadable: return "No se pudo abrir el archivo de audio."
            case .conversionFailed: return "No se pudo convertir el audio."
            case .tooShort: return "La grabación es demasiado corta (mínimo 1 segundo)."
            }
        }
    }

    static var targetFormat: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: FeatureExtractor.sampleRate,
                      channels: 1, interleaved: false)!
    }

    /// Lee cualquier formato que admita iOS (wav, mp3, m4a, aiff, caf…) como mono a 22,05 kHz.
    static func loadMono(_ url: URL, maxSeconds: Double = FeatureExtractor.maxSeconds) throws -> [Float] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let file = try? AVAudioFile(forReading: url) else { throw AudioError.unreadable }
        let source = file.processingFormat
        let frames = AVAudioFrameCount(min(Double(file.length), maxSeconds * source.sampleRate))
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames) else {
            throw AudioError.unreadable
        }
        try file.read(into: input, frameCount: frames)
        return try convert(input)
    }

    static func convert(_ input: AVAudioPCMBuffer) throws -> [Float] {
        let target = targetFormat
        guard let converter = AVAudioConverter(from: input.format, to: target) else { throw AudioError.conversionFailed }
        let ratio = target.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw AudioError.conversionFailed
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, error == nil, let data = output.floatChannelData else {
            throw AudioError.conversionFailed
        }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    /// Guarda muestras mono como WAV (para conservar las muestras de la biblioteca).
    static func writeWAV(_ samples: [Float], to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: FeatureExtractor.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw AudioError.conversionFailed
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
    }
}
