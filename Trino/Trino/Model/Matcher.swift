import Foundation

struct Sample: Codable, Identifiable, Hashable {
    enum Source: String, Codable { case microphone, file, confirmed }
    let id: UUID
    let fileName: String
    var embedding: [Float]
    var snr: Float
    let addedAt: Date
    let source: Source
}

struct Species: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var category: String
    var samples: [Sample]
    let createdAt: Date

    /// Un sonido solo "vale" (se usa para reconocer) con al menos 4 muestras coherentes.
    var isValidated: Bool { samples.count >= Matcher.minSamples }
    var missing: Int { max(0, Matcher.minSamples - samples.count) }
}

struct Candidate: Identifiable, Hashable {
    enum Quality: String { case high = "Alta", medium = "Media", low = "Baja" }
    let speciesID: UUID
    let name: String
    let category: String
    let distance: Float
    let threshold: Float
    let validated: Bool
    var id: UUID { speciesID }
    var isMatch: Bool { distance <= threshold }
    var quality: Quality {
        let r = distance / max(threshold, 1e-6)
        return r < 0.6 ? .high : (r <= 1 ? .medium : .low)
    }
}

struct IdentifyResult {
    /// Especie validada reconocida (nil = sonido desconocido para la biblioteca).
    let best: Candidate?
    /// Las 3 más parecidas (incluye especies aún en verificación).
    let candidates: [Candidate]
}

/// Lógica pura de reconocimiento y verificación (sin estado; fácil de probar).
enum Matcher {
    static let minSamples = 4
    static let thresholdFactor: Float = 1.8
    static let thresholdMargin: Float = 0.05
    static let defaultSpread: Float = 0.6
    /// Regla de muestra distinta: más lejos que 1,8× la distancia típica del resto y que 3 desviaciones.
    static let outlierFactor: Float = 1.8
    static let outlierSigmas: Float = 3
    static let minSNR: Float = 3

    static func spread(_ species: Species) -> Float {
        let e = species.samples.map(\.embedding)
        guard e.count >= 2 else { return defaultSpread }
        var d: [Float] = []
        for i in 0..<e.count { for j in (i + 1)..<e.count { d.append(FeatureExtractor.distance(e[i], e[j])) } }
        return median(d)
    }

    static func threshold(_ species: Species) -> Float {
        spread(species) * thresholdFactor + thresholdMargin
    }

    /// Media de las 3 muestras más cercanas.
    static func score(_ embedding: [Float], _ species: Species) -> Float {
        let d = species.samples.map { FeatureExtractor.distance(embedding, $0.embedding) }.sorted()
        guard !d.isEmpty else { return .infinity }
        let k = Array(d.prefix(3))
        return k.reduce(0, +) / Float(k.count)
    }

    static func identify(_ embedding: [Float], in library: [Species]) -> IdentifyResult {
        let all = library.filter { !$0.samples.isEmpty }.map { s in
            Candidate(speciesID: s.id, name: s.name, category: s.category,
                      distance: score(embedding, s), threshold: threshold(s), validated: s.isValidated)
        }
        .sorted { $0.distance / $0.threshold < $1.distance / $1.threshold }
        let best = all.first { $0.validated && $0.isMatch }
        return IdentifyResult(best: best, candidates: Array(all.prefix(3)))
    }

    /// Índice de la muestra que no encaja con las demás, o nil si todas son coherentes.
    static func findOutlier(_ embeddings: [[Float]]) -> Int? {
        let n = embeddings.count
        guard n >= minSamples else { return nil }
        var D = [[Float]](repeating: [Float](repeating: 0, count: n), count: n)
        for i in 0..<n { for j in (i + 1)..<n {
            let d = FeatureExtractor.distance(embeddings[i], embeddings[j])
            D[i][j] = d; D[j][i] = d
        } }
        let meanDist = (0..<n).map { i in (0..<n).filter { $0 != i }.map { D[i][$0] }.reduce(0, +) / Float(n - 1) }
        let candidate = meanDist.indices.max { meanDist[$0] < meanDist[$1] }!
        let others = (0..<n).filter { $0 != candidate }

        var internal: [Float] = []
        for a in 0..<others.count { for b in (a + 1)..<others.count { internal.append(D[others[a]][others[b]]) } }
        let ref = median(internal)
        let sd = max(stdDev(internal), 0.05)
        let toOthers = median(others.map { D[candidate][$0] })
        return (toOthers > outlierFactor * ref && toOthers > ref + outlierSigmas * sd) ? candidate : nil
    }

    static func median(_ v: [Float]) -> Float {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func stdDev(_ v: [Float]) -> Float {
        guard !v.isEmpty else { return 0 }
        let m = v.reduce(0, +) / Float(v.count)
        return sqrt(v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Float(v.count))
    }
}
