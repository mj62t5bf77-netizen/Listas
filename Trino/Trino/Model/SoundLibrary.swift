import Foundation

/// Biblioteca de sonidos que la app va aprendiendo.
@MainActor
final class SoundLibrary: ObservableObject {
    struct LogEntry: Codable, Identifiable, Hashable {
        let id: UUID
        let date: Date
        let text: String
    }

    struct AddOutcome {
        let accepted: Bool
        let removed: [Sample]
        let speciesName: String
        let count: Int
        let validated: Bool
        var warning: String?

        var message: String {
            var parts: [String] = []
            if !accepted {
                parts.append("La muestra nueva era distinta a las demás de «\(speciesName)» y se ha descartado.")
            } else if !removed.isEmpty {
                parts.append("Muestra guardada. Se eliminó \(removed.count == 1 ? "una muestra anterior que era distinta" : "\(removed.count) muestras distintas").")
            } else {
                parts.append("Muestra guardada.")
            }
            parts.append(validated
                         ? "«\(speciesName)» está validado con \(count) muestras."
                         : "«\(speciesName)»: \(count) de \(Matcher.minSamples) muestras. Faltan \(Matcher.minSamples - count) para que cuente.")
            if let warning { parts.append(warning) }
            return parts.joined(separator: " ")
        }
    }

    enum LibraryError: LocalizedError {
        case tooNoisy(Float), tooShort, analysisFailed
        var errorDescription: String? {
            switch self {
            case .tooNoisy(let snr): return String(format: "Hay demasiado ruido de fondo (%.1f dB). Acércate o graba en un momento más tranquilo.", snr)
            case .tooShort: return "Apenas hay sonido en la grabación."
            case .analysisFailed: return "No se pudo analizar el sonido (¿es demasiado corto?)."
            }
        }
    }

    struct Stored: Codable {
        var version = FeatureExtractor.version
        var species: [Species] = []
        var log: [LogEntry] = []
    }

    @Published private(set) var species: [Species] = []
    @Published private(set) var log: [LogEntry] = []

    let directory: URL
    var samplesDirectory: URL { directory.appendingPathComponent("Samples", isDirectory: true) }
    private var fileURL: URL { directory.appendingPathComponent("library.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Trino", isDirectory: true)
        try? FileManager.default.createDirectory(at: samplesDirectory, withIntermediateDirectories: true)
        load()
    }

    var sortedSpecies: [Species] {
        species.sorted { ($0.isValidated ? 0 : 1, $0.name.lowercased()) < ($1.isValidated ? 0 : 1, $1.name.lowercased()) }
    }

    func species(id: UUID) -> Species? { species.first { $0.id == id } }

    func identify(_ embedding: [Float]) -> IdentifyResult { Matcher.identify(embedding, in: species) }

    // MARK: - Altas y bajas

    @discardableResult
    func createSpecies(name: String, category: String) -> Species {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = species.first(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            return existing
        }
        let s = Species(id: UUID(), name: clean, category: category, samples: [], createdAt: .now)
        species.append(s)
        save()
        return s
    }

    func rename(_ id: UUID, to name: String, category: String) {
        guard let i = index(id) else { return }
        species[i].name = name
        species[i].category = category
        save()
    }

    func deleteSpecies(_ id: UUID) {
        guard let i = index(id) else { return }
        species[i].samples.forEach { removeFile($0) }
        species.remove(at: i)
        save()
    }

    func deleteSample(_ sampleID: UUID, from speciesID: UUID) {
        guard let i = index(speciesID), let j = species[i].samples.firstIndex(where: { $0.id == sampleID }) else { return }
        removeFile(species[i].samples.remove(at: j))
        save()
    }

    func sampleURL(_ sample: Sample) -> URL { samplesDirectory.appendingPathComponent(sample.fileName) }

    /// Añade una muestra, comprueba que todas sean coherentes y elimina la que sea distinta.
    func addSample(audio: [Float], analysis: FeatureExtractor.Result, to speciesID: UUID,
                   source: Sample.Source) throws -> AddOutcome {
        guard analysis.snr >= Matcher.minSNR else { throw LibraryError.tooNoisy(analysis.snr) }
        guard analysis.activeSeconds >= 0.2 else { throw LibraryError.tooShort }
        guard let i = index(speciesID) else { throw LibraryError.analysisFailed }

        let sample = Sample(id: UUID(), fileName: UUID().uuidString + ".wav", embedding: analysis.embedding,
                            snr: analysis.snr, addedAt: .now, source: source)
        try AudioIO.writeWAV(audio, to: sampleURL(sample))

        // ¿Se parece más a otra especie validada que a esta?
        var warning: String?
        let others = species.filter { $0.id != speciesID && $0.isValidated }
        if let other = Matcher.identify(analysis.embedding, in: others).best,
           species[i].samples.count >= 2,
           Matcher.score(analysis.embedding, species[i]) > other.distance {
            warning = "Ojo: esta muestra se parece más a «\(other.name)»."
        }

        let wasValidated = species[i].isValidated
        species[i].samples.append(sample)
        var removed: [Sample] = []
        while species[i].samples.count >= Matcher.minSamples,
              let out = Matcher.findOutlier(species[i].samples.map(\.embedding)) {
            let gone = species[i].samples.remove(at: out)
            removeFile(gone)
            removed.append(gone)
            addLog("«\(species[i].name)»: eliminada una muestra distinta del \(gone.addedAt.formatted(date: .abbreviated, time: .shortened)).")
        }
        let accepted = !removed.contains { $0.id == sample.id }
        let s = species[i]
        if !wasValidated && s.isValidated {
            addLog("«\(s.name)» validado con \(s.samples.count) muestras.")
        }
        save()
        return AddOutcome(accepted: accepted, removed: removed.filter { $0.id != sample.id },
                          speciesName: s.name, count: s.samples.count, validated: s.isValidated, warning: warning)
    }

    // MARK: - Importar una base de sonidos

    struct ImportReport {
        var added = 0
        var discarded = 0
        var failed: [String] = []
        var species: Set<String> = []
        var summary: String {
            var s = "\(added) muestras añadidas en \(species.count) especies."
            if discarded > 0 { s += " \(discarded) descartadas por ser distintas o tener mucho ruido." }
            if !failed.isEmpty { s += " No se pudieron leer: \(failed.prefix(5).joined(separator: ", "))." }
            return s
        }
    }

    /// Importa archivos sueltos o carpetas. El nombre de la especie sale de la subcarpeta
    /// («Turdus merula/01.mp3») o del nombre del archivo («Turdus merula - 01.mp3»,
    /// «XC123456 - Common Blackbird - Turdus merula.mp3»).
    func importBase(_ urls: [URL], category: String = "Ave", progress: @escaping (Double) -> Void) async -> ImportReport {
        var report = ImportReport()
        var items: [(URL, String)] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                // Copiamos a un temporal para poder leer fuera del acceso de seguridad.
                let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
                while let file = enumerator?.nextObject() as? URL {
                    guard Self.audioExtensions.contains(file.pathExtension.lowercased()) else { continue }
                    let parent = file.deletingLastPathComponent()
                    let name = parent.standardizedFileURL == url.standardizedFileURL
                        ? Self.speciesName(fromFile: file) : parent.lastPathComponent
                    if let copy = Self.tempCopy(file) { items.append((copy, name)) }
                }
            } else if let copy = Self.tempCopy(url) {
                items.append((copy, Self.speciesName(fromFile: url)))
            }
        }

        for (n, (file, name)) in items.enumerated() {
            defer {
                try? FileManager.default.removeItem(at: file)
                progress(Double(n + 1) / Double(max(items.count, 1)))
            }
            let analyzed = await Task.detached(priority: .userInitiated) { () -> ([Float], FeatureExtractor.Result)? in
                guard let audio = try? AudioIO.loadMono(file), let r = FeatureExtractor.analyze(audio) else { return nil }
                return (audio, r)
            }.value
            guard let pair = analyzed else { report.failed.append(file.lastPathComponent); continue }
            let (audio, result) = pair
            let s = createSpecies(name: name, category: category)
            do {
                let outcome = try addSample(audio: audio, analysis: result, to: s.id, source: .file)
                if outcome.accepted { report.added += 1 } else { report.discarded += 1 }
                report.discarded += outcome.removed.count
                report.species.insert(s.name)
            } catch {
                report.discarded += 1
            }
        }
        addLog("Importación: " + report.summary)
        save()
        return report
    }

    static let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "aif", "aiff", "caf", "flac"]

    static func speciesName(fromFile url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent
        let parts = base.components(separatedBy: " - ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { part in
                !part.isEmpty
                    && part.range(of: #"^(XC|xc)?\d+$"#, options: .regularExpression) == nil
            }
        var name = parts.last ?? base
        name = name.replacingOccurrences(of: #"[_\-\s]*\(?\d+\)?$"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? base : name
    }

    private static func tempCopy(_ url: URL) -> URL? {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
        return (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : nil
    }

    // MARK: - Persistencia

    private func index(_ id: UUID) -> Int? { species.firstIndex { $0.id == id } }

    private func removeFile(_ sample: Sample) {
        try? FileManager.default.removeItem(at: sampleURL(sample))
    }

    private func addLog(_ text: String) {
        log.insert(LogEntry(id: UUID(), date: .now, text: text), at: 0)
        if log.count > 200 { log.removeLast(log.count - 200) }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              var stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        if stored.version != FeatureExtractor.version {
            // El algoritmo cambió: recalcula las huellas desde los WAV guardados.
            for i in stored.species.indices {
                for j in stored.species[i].samples.indices {
                    let s = stored.species[i].samples[j]
                    let url = samplesDirectory.appendingPathComponent(s.fileName)
                    if let audio = try? AudioIO.loadMono(url), let r = FeatureExtractor.analyze(audio) {
                        stored.species[i].samples[j].embedding = r.embedding
                        stored.species[i].samples[j].snr = r.snr
                    }
                }
            }
            stored.version = FeatureExtractor.version
        }
        species = stored.species
        log = stored.log
    }

    private func save() {
        let stored = Stored(version: FeatureExtractor.version, species: species, log: log)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
