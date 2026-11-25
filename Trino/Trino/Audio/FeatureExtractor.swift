import Foundation
import Accelerate

/// "Huella acústica" de un sonido: un vector que resume timbre, tono y ritmo de la parte
/// activa de la grabación (se descartan los silencios y se resta el ruido de fondo).
///
/// Bloques:
///  1. Media de MFCC 1–19 (timbre)          4. Perfil espectral en escala mel (rango de frecuencias)
///  2. Desviación de MFCC (variación)       5. Centroide, frecuencia dominante, ancho de banda y planitud
///  3. Desviación de los deltas (ritmo / modulación)
/// Cada bloque se normaliza y pondera; la distancia entre sonidos es euclídea.
enum FeatureExtractor {
    static let version = 1
    static let sampleRate: Double = 22_050
    static let frameSize = 1024
    static let hop = 512
    static let melBands = 40
    static let mfccCount = 20
    static let minFrequency: Double = 300
    static let maxFrequency: Double = 10_000
    static let blockWeights: [Float] = [1.0, 0.6, 0.4, 1.2, 0.8]
    static let maxSeconds: Double = 60

    struct Result {
        let embedding: [Float]
        /// Relación señal/ruido estimada (dB). Por debajo de ~3 dB la muestra no es fiable.
        let snr: Float
        let activeSeconds: Double
    }

    private static let bins = frameSize / 2 + 1
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                            count: frameSize, isHalfWindow: false)
    private static let melFilters: [[Float]] = makeMelFilters()
    private static let dctMatrix: [[Float]] = (0..<mfccCount).map { k in
        (0..<melBands).map { n in Float(cos(Double.pi * Double(k) * (Double(n) + 0.5) / Double(melBands))) }
    }
    private static let binFrequencies: [Float] = (0..<bins).map { Float(Double($0) * sampleRate / Double(frameSize)) }

    static func analyze(_ input: [Float]) -> Result? {
        let samples = Array(input.prefix(Int(maxSeconds * sampleRate)))
        guard samples.count >= frameSize * 8,
              let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: frameSize,
                                                           direction: .forward, transformType: .complexComplex,
                                                           ofType: Float.self) else { return nil }

        // 1. Espectrograma de potencia
        let zeros = [Float](repeating: 0, count: frameSize)
        var power: [[Float]] = []
        var energy: [Float] = []
        var start = 0
        while start + frameSize <= samples.count {
            let frame = vDSP.multiply(samples[start..<(start + frameSize)], window)
            let out = dft.transform(inputReal: frame, inputImaginary: zeros)
            var p = [Float](repeating: 0, count: bins)
            for k in 0..<bins { p[k] = out.real[k] * out.real[k] + out.imaginary[k] * out.imaginary[k] }
            power.append(p)
            energy.append(vDSP.sum(p))
            start += hop
        }
        let n = power.count

        // 2. Ruido de fondo (20 % de tramas más silenciosas) y tramas activas
        let sorted = energy.sorted()
        let p20 = sorted[Int(Double(n) * 0.2)]
        let p80 = sorted[Int(Double(n) * 0.8)]
        let p95 = sorted[min(n - 1, Int(Double(n) * 0.95))]
        var noise = [Float](repeating: 0, count: bins)
        var noiseCount: Float = 0
        for i in 0..<n where energy[i] <= p20 {
            noise = vDSP.add(noise, power[i]); noiseCount += 1
        }
        noise = vDSP.divide(noise, max(noiseCount, 1))
        var active = (0..<n).filter { energy[$0] >= 0.25 * p95 && energy[$0] >= 2 * p20 }
        if active.count < 5 { active = (0..<n).filter { energy[$0] >= p80 } }
        guard active.count >= 3 else { return nil }

        let noiseEnergy = max(vDSP.sum(noise), 1e-12)
        let activeEnergy = active.reduce(Float(0)) { $0 + energy[$1] } / Float(active.count)
        let snr = 10 * log10(max(activeEnergy / noiseEnergy, 1e-6))

        // 3. Resta espectral, log-mel y MFCC de todas las tramas (los deltas necesitan vecinas)
        var logMel: [[Float]] = []
        var mfcc: [[Float]] = []
        var cleaned: [[Float]] = []
        for p in power {
            var c = [Float](repeating: 0, count: bins)
            for k in 0..<bins { c[k] = max(p[k] - 2 * noise[k], 0.05 * p[k]) }
            cleaned.append(c)
            let mel = melFilters.map { log10(vDSP.dot($0, c) + 1e-10) }
            logMel.append(mel)
            mfcc.append(dctMatrix.map { vDSP.dot($0, mel) })
        }

        // 4. Estadísticos sobre tramas activas
        var mfccRows: [[Float]] = []
        var deltaRows: [[Float]] = []
        var melRows: [[Float]] = []
        var centroid: [Float] = [], dominant: [Float] = [], bandwidth: [Float] = [], flatness: [Float] = []
        let nyquist = Float(sampleRate / 2)
        for i in active {
            mfccRows.append(Array(mfcc[i].dropFirst()))
            if i > 0 && i < n - 1 {
                deltaRows.append(Array(vDSP.subtract(mfcc[i + 1], mfcc[i - 1]).dropFirst()))
            } else {
                deltaRows.append([Float](repeating: 0, count: mfccCount - 1))
            }
            melRows.append(logMel[i])

            let c = cleaned[i]
            let total = vDSP.sum(c) + 1e-12
            let cen = vDSP.dot(c, binFrequencies) / total
            var spread: Float = 0
            for k in 0..<bins { let d = binFrequencies[k] - cen; spread += c[k] * d * d }
            let logMean = c.reduce(Float(0)) { $0 + log($1 + 1e-12) } / Float(bins)
            centroid.append(cen / nyquist)
            bandwidth.append(sqrt(spread / total) / nyquist)
            dominant.append(binFrequencies[Int(vDSP.indexOfMaximum(c).0)] / nyquist)
            flatness.append(exp(logMean) / (vDSP.mean(c) + 1e-12))
        }

        let profile = columnMean(melRows)
        let profileMean = vDSP.mean(profile)
        let blocks: [[Float]] = [
            unit(columnMean(mfccRows)),
            unit(columnStd(mfccRows)),
            unit(columnStd(deltaRows)),
            unit(profile.map { $0 - profileMean }),
            [mean(centroid), std(centroid), mean(dominant), std(dominant),
             mean(bandwidth), std(bandwidth), mean(flatness), std(flatness)],
        ]
        var embedding: [Float] = []
        for (block, w) in zip(blocks, blockWeights) { embedding += block.map { $0 * w } }

        return Result(embedding: embedding, snr: snr,
                      activeSeconds: Double(active.count * hop) / sampleRate)
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        return sqrt(vDSP.distanceSquared(a, b))
    }

    // MARK: - Utilidades

    private static func makeMelFilters() -> [[Float]] {
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        func hz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
        let lo = mel(minFrequency), hi = mel(maxFrequency)
        let points = (0..<(melBands + 2)).map { hz(lo + (hi - lo) * Double($0) / Double(melBands + 1)) }
        return (0..<melBands).map { b in
            let l = points[b], c = points[b + 1], r = points[b + 2]
            return (0..<bins).map { k in
                let f = Double(k) * sampleRate / Double(frameSize)
                if f > l && f <= c { return Float((f - l) / (c - l)) }
                if f > c && f < r { return Float((r - f) / (r - c)) }
                return 0
            }
        }
    }

    private static func columnMean(_ rows: [[Float]]) -> [Float] {
        guard let first = rows.first else { return [] }
        var acc = [Float](repeating: 0, count: first.count)
        for r in rows { acc = vDSP.add(acc, r) }
        return vDSP.divide(acc, Float(rows.count))
    }

    private static func columnStd(_ rows: [[Float]]) -> [Float] {
        let m = columnMean(rows)
        guard !m.isEmpty else { return [] }
        var acc = [Float](repeating: 0, count: m.count)
        for r in rows {
            let d = vDSP.subtract(r, m)
            acc = vDSP.add(acc, vDSP.multiply(d, d))
        }
        return vDSP.divide(acc, Float(rows.count)).map { sqrt($0) }
    }

    private static func mean(_ v: [Float]) -> Float { v.isEmpty ? 0 : vDSP.mean(v) }

    private static func std(_ v: [Float]) -> Float {
        guard !v.isEmpty else { return 0 }
        let m = vDSP.mean(v)
        return sqrt(v.reduce(Float(0)) { $0 + ($1 - m) * ($1 - m) } / Float(v.count))
    }

    private static func unit(_ v: [Float]) -> [Float] {
        let norm = sqrt(vDSP.sumOfSquares(v))
        return norm > 1e-9 ? vDSP.divide(v, norm) : v
    }
}
