import Foundation
import SoundAnalysis
import AVFoundation

/// Clasificador de sonidos integrado en iOS (SoundAnalysis, ~300 categorías, sin internet).
/// Dice *qué tipo de animal* suena (ave, perro, rana, grillo…) aunque la biblioteca esté vacía.
struct AnimalGuess: Hashable {
    let label: String
    let identifier: String
    let confidence: Double
    let isBird: Bool
}

enum AnimalLabels {
    /// Palabra clave del identificador de Apple → nombre en español. Se comprueban en orden.
    private static let table: [(String, String)] = [
        ("owl", "Búho / lechuza"), ("crow", "Córvido (cuervo, corneja…)"), ("pigeon", "Paloma"), ("dove", "Paloma / tórtola"),
        ("duck", "Pato"), ("goose", "Ganso"), ("rooster", "Gallo"), ("chicken", "Gallina"), ("turkey", "Pavo"),
        ("gull", "Gaviota"), ("seagull", "Gaviota"), ("bird", "Ave"), ("chirp", "Ave (gorjeo)"), ("tweet", "Ave (gorjeo)"),
        ("dog", "Perro"), ("cat", "Gato"), ("cow", "Vaca"), ("horse", "Caballo"), ("pig", "Cerdo"),
        ("sheep", "Oveja"), ("goat", "Cabra"), ("frog", "Rana / sapo"), ("cricket", "Grillo"), ("cicada", "Cigarra"),
        ("bee", "Abeja"), ("mosquito", "Mosquito"), ("fly", "Mosca"), ("insect", "Insecto"),
        ("lion", "León"), ("elephant", "Elefante"), ("whale", "Ballena"), ("snake", "Serpiente"),
        ("rattlesnake", "Serpiente de cascabel"), ("wolf", "Lobo"), ("coyote", "Coyote"), ("monkey", "Mono"),
        ("animal", "Animal"),
    ]
    private static let birdWords: Set<String> = ["owl", "crow", "pigeon", "dove", "duck", "goose", "rooster",
                                                  "chicken", "turkey", "gull", "seagull", "bird", "chirp", "tweet"]

    static func guess(identifier: String, confidence: Double) -> AnimalGuess? {
        let tokens = Set(identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " }).map(String.init))
        guard let entry = table.first(where: { tokens.contains($0.0) }) else { return nil }
        return AnimalGuess(label: entry.1, identifier: identifier, confidence: confidence,
                           isBird: birdWords.contains(entry.0))
    }

    /// Mejor categoría animal de una lista de clasificaciones.
    static func best(from classifications: [SNClassification], minConfidence: Double = 0.25) -> AnimalGuess? {
        classifications
            .compactMap { guess(identifier: $0.identifier, confidence: $0.confidence) }
            .filter { $0.confidence >= minConfidence }
            .max { $0.confidence < $1.confidence }
    }
}

final class ClassificationObserver: NSObject, SNResultsObserving {
    var onResult: (([SNClassification]) -> Void)?
    private(set) var accumulated: [String: (sum: Double, count: Int)] = [:]

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        for c in r.classifications.prefix(15) {
            let prev = accumulated[c.identifier] ?? (0, 0)
            accumulated[c.identifier] = (prev.sum + c.confidence, prev.count + 1)
        }
        onResult?(r.classifications)
    }

    /// Para archivos: categoría animal con mayor confianza media.
    func bestAnimal() -> AnimalGuess? {
        accumulated.compactMap { id, v -> AnimalGuess? in
            AnimalLabels.guess(identifier: id, confidence: v.sum / Double(max(v.count, 1)))
        }
        .filter { $0.confidence >= 0.15 }
        .max { $0.confidence < $1.confidence }
    }
}

enum FileAnimalClassifier {
    static func classify(_ url: URL) -> AnimalGuess? {
        guard let analyzer = try? SNAudioFileAnalyzer(url: url),
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 48_000)
        request.overlapFactor = 0.5
        let observer = ClassificationObserver()
        guard (try? analyzer.add(request, withObserver: observer)) != nil else { return nil }
        analyzer.analyze()
        return observer.bestAnimal()
    }
}
