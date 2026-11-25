import XCTest
@testable import Trino

/// Señales sintéticas que imitan cantos distintos (las mismas que se usaron para afinar umbrales).
enum Synth {
    static let sr = Float(FeatureExtractor.sampleRate)

    static func call(_ kind: Character, seconds: Float = 4, snr: Float = 15, seed: UInt64) -> [Float] {
        var rng = SplitMix(seed: seed)
        let n = Int(seconds * sr)
        var x = [Float](repeating: 0, count: n)
        let jitter = 1 + (rng.next() - 0.5) * 0.08
        func burst(_ start: Float, _ dur: Float, _ f: (Float) -> Float) {
            let a = Int(start * sr), len = Int(dur * sr)
            guard a + len < n else { return }
            for i in 0..<len {
                let t = Float(i) / sr
                let w = 0.5 - 0.5 * cos(2 * .pi * Float(i) / Float(len))
                x[a + i] += f(t) * w
            }
        }
        switch kind {
        case "A": // silbido descendente 5 → 3 kHz
            var s: Float = 0.2
            while s < seconds - 0.4 { burst(s, 0.25) { t in sin(2 * .pi * (5000 * jitter * t - 4000 * jitter * t * t)) }; s += 0.6 }
        case "B": // trino rápido a 2,2 kHz
            var s: Float = 0.3
            while s < seconds - 0.3 { burst(s, 0.04) { t in sin(2 * .pi * 2200 * jitter * t) }; s += 0.08 }
        default: // llamada armónica grave a 900 Hz
            var s: Float = 0.3
            while s < seconds - 0.5 {
                burst(s, 0.35) { t in (1...5).reduce(Float(0)) { $0 + sin(2 * .pi * 900 * jitter * Float($1) * t) / Float($1) } }
                s += 1
            }
        }
        let power = x.reduce(0) { $0 + $1 * $1 } / Float(n)
        let noiseAmp = sqrt(power) / pow(10, snr / 20)
        return x.map { $0 + noiseAmp * rng.gaussian() }
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func nextUInt() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func next() -> Float { Float(nextUInt() >> 40) / Float(1 << 24) }
    mutating func gaussian() -> Float {
        let u1 = max(next(), 1e-7), u2 = next()
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
}

final class TrinoTests: XCTestCase {
    private func embed(_ k: Character, _ seed: UInt64, snr: Float = 15) -> [Float] {
        FeatureExtractor.analyze(Synth.call(k, snr: snr, seed: seed))!.embedding
    }

    private func species(_ name: String, _ k: Character, count: Int = 5, seed: UInt64) -> Species {
        let samples = (0..<count).map { i in
            Sample(id: UUID(), fileName: "x", embedding: embed(k, seed + UInt64(i)), snr: 15, addedAt: .now, source: .file)
        }
        return Species(id: UUID(), name: name, category: "Ave", samples: samples, createdAt: .now)
    }

    func testSameSpeciesIsCloserThanDifferentSpecies() {
        let a1 = embed("A", 1), a2 = embed("A", 2), b = embed("B", 3), c = embed("C", 4)
        XCTAssertLessThan(FeatureExtractor.distance(a1, a2), FeatureExtractor.distance(a1, b))
        XCTAssertLessThan(FeatureExtractor.distance(a1, a2), FeatureExtractor.distance(a1, c))
    }

    func testIdentifiesKnownAndRejectsUnknown() {
        let lib = [species("Silbador", "A", seed: 10), species("Trinador", "B", seed: 20)]
        XCTAssertEqual(Matcher.identify(embed("A", 99), in: lib).best?.name, "Silbador")
        XCTAssertEqual(Matcher.identify(embed("B", 98), in: lib).best?.name, "Trinador")
        XCTAssertNil(Matcher.identify(embed("C", 97), in: lib).best, "Un sonido que no está debe salir como desconocido")
    }

    func testPendingSpeciesIsNotUsedForRecognition() {
        let pending = species("Silbador", "A", count: 3, seed: 30)
        XCTAssertFalse(pending.isValidated)
        XCTAssertNil(Matcher.identify(embed("A", 31), in: [pending]).best)
    }

    func testOutlierIsDetected() {
        var e = (0..<4).map { embed("A", 40 + UInt64($0)) }
        e.insert(embed("C", 50), at: 2)
        XCTAssertEqual(Matcher.findOutlier(e), 2)
        XCTAssertNil(Matcher.findOutlier((0..<5).map { embed("A", 60 + UInt64($0), snr: 20) }))
    }

    @MainActor
    func testLibraryValidatesWithFourAndDropsTheDifferentOne() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let lib = SoundLibrary(directory: dir)
        let s = lib.createSpecies(name: "Silbador", category: "Ave")
        func add(_ k: Character, _ seed: UInt64) throws -> SoundLibrary.AddOutcome {
            let audio = Synth.call(k, snr: 18, seed: seed)
            return try lib.addSample(audio: audio, analysis: FeatureExtractor.analyze(audio)!, to: s.id, source: .file)
        }
        XCTAssertFalse(try add("A", 1).validated)
        XCTAssertFalse(try add("A", 2).validated)
        XCTAssertFalse(try add("A", 3).validated)
        XCTAssertTrue(try add("A", 4).validated)
        let intruder = try add("C", 5)
        XCTAssertFalse(intruder.accepted, "La muestra distinta debe eliminarse")
        XCTAssertEqual(lib.species(id: s.id)?.samples.count, 4)
        try? FileManager.default.removeItem(at: dir)
    }

    func testSpeciesNameFromFileName() {
        XCTAssertEqual(SoundLibrary.speciesName(fromFile: URL(fileURLWithPath: "/x/Turdus merula - 01.mp3")), "Turdus merula")
        XCTAssertEqual(SoundLibrary.speciesName(fromFile: URL(fileURLWithPath: "/x/XC123456 - Common Blackbird - Turdus merula.mp3")), "Turdus merula")
        XCTAssertEqual(SoundLibrary.speciesName(fromFile: URL(fileURLWithPath: "/x/mirlo_3.wav")), "mirlo")
    }

    func testAnimalLabels() {
        XCTAssertEqual(AnimalLabels.guess(identifier: "dog_bark", confidence: 0.9)?.label, "Perro")
        XCTAssertEqual(AnimalLabels.guess(identifier: "bird_vocalization", confidence: 0.9)?.isBird, true)
        XCTAssertNil(AnimalLabels.guess(identifier: "baseball_bat", confidence: 0.9))
    }
}
