import Foundation
import AVFoundation
import SoundAnalysis

/// Buffer circular (hilo seguro) con los últimos segundos de audio a 22,05 kHz.
final class RingBuffer: @unchecked Sendable {
    private var storage: [Float]
    private var write = 0
    private var filled = 0
    private let lock = NSLock()

    init(seconds: Double) {
        storage = [Float](repeating: 0, count: Int(seconds * FeatureExtractor.sampleRate))
    }

    func append(_ samples: UnsafeBufferPointer<Float>) {
        lock.lock(); defer { lock.unlock() }
        for s in samples {
            storage[write] = s
            write = (write + 1) % storage.count
        }
        filled = min(storage.count, filled + samples.count)
    }

    func snapshot(seconds: Double) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let n = min(filled, Int(seconds * FeatureExtractor.sampleRate))
        var out = [Float](repeating: 0, count: n)
        var idx = (write - n + storage.count) % storage.count
        for i in 0..<n { out[i] = storage[idx]; idx = (idx + 1) % storage.count }
        return out
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        filled = 0; write = 0
    }
}

/// Escucha el micrófono, clasifica el tipo de animal con SoundAnalysis y compara la
/// huella acústica de los últimos segundos con la biblioteca aprendida.
@MainActor
final class LiveListener: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var level: Float = 0
    @Published private(set) var animal: AnimalGuess?
    @Published private(set) var result: IdentifyResult?
    @Published private(set) var lastAnalysis: FeatureExtractor.Result?
    @Published var errorMessage: String?

    static let windowSeconds = 5.0
    private let engine = AVAudioEngine()
    private let ring = RingBuffer(seconds: 12)
    private var streamAnalyzer: SNAudioStreamAnalyzer?
    private let observer = ClassificationObserver()
    private let analysisQueue = DispatchQueue(label: "trino.analysis")
    private var timer: Timer?
    private var analyzing = false
    private weak var library: SoundLibrary?

    func start(library: SoundLibrary) async {
        guard !isListening else { return }
        self.library = library
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = "Activa el micrófono para Trino en Ajustes."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard let converter = AVAudioConverter(from: format, to: AudioIO.targetFormat) else {
                errorMessage = "Formato de micrófono no compatible."
                return
            }
            let analyzer = SNAudioStreamAnalyzer(format: format)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 48_000)
            request.overlapFactor = 0.5
            observer.onResult = { [weak self] classifications in
                let guess = AnimalLabels.best(from: classifications)
                Task { @MainActor in self?.animal = guess ?? self?.animal }
            }
            try analyzer.add(request, withObserver: observer)
            streamAnalyzer = analyzer

            let ring = self.ring
            let queue = analysisQueue
            let target = AudioIO.targetFormat
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
                queue.async { analyzer.analyze(buffer, atAudioFramePosition: time.sampleTime) }

                let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / format.sampleRate) + 64
                guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
                var fed = false
                _ = converter.convert(to: out, error: nil) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true; status.pointee = .haveData; return buffer
                }
                guard let ch = out.floatChannelData else { return }
                let ptr = UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))
                ring.append(ptr)
                let rms = sqrt(ptr.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(ptr.count, 1)))
                Task { @MainActor in self?.level = min(1, rms * 8) }
            }
            engine.prepare()
            try engine.start()
            ring.reset()
            animal = nil
            result = nil
            isListening = true
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.analyzeWindow() }
            }
        } catch {
            errorMessage = "No se pudo iniciar el micrófono: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard isListening else { return }
        timer?.invalidate(); timer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        streamAnalyzer?.completeAnalysis()
        streamAnalyzer = nil
        isListening = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Últimos segundos grabados, para guardarlos como muestra.
    func currentClip() -> [Float] { ring.snapshot(seconds: Self.windowSeconds) }

    private func analyzeWindow() {
        guard !analyzing, let library else { return }
        let clip = ring.snapshot(seconds: Self.windowSeconds)
        guard clip.count >= Int(FeatureExtractor.sampleRate * 2) else { return }
        analyzing = true
        let species = library.species
        Task.detached(priority: .userInitiated) {
            let analysis = FeatureExtractor.analyze(clip)
            let match = analysis.flatMap { a in a.snr >= Matcher.minSNR ? Matcher.identify(a.embedding, in: species) : nil }
            await MainActor.run {
                self.analyzing = false
                self.lastAnalysis = analysis
                if let match { self.result = match }
            }
        }
    }
}
