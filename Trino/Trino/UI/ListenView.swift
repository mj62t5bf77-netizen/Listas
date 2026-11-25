import SwiftUI
import UniformTypeIdentifiers

struct ListenView: View {
    @EnvironmentObject private var library: SoundLibrary
    @EnvironmentObject private var listener: LiveListener
    @State private var teach: CapturedSound?
    @State private var importing = false
    @State private var fileResult: FileAnalysis?
    @State private var analyzingFile = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    micButton
                    if listener.isListening {
                        LevelMeter(level: listener.level).frame(height: 8).padding(.horizontal, 40)
                        Text("Escuchando… acerca el iPhone al sonido").font(.footnote).foregroundStyle(.secondary)
                    }

                    if let animal = listener.animal {
                        AnimalCard(animal: animal)
                    }
                    if let result = listener.result {
                        ResultCard(result: result, library: library)
                    } else if listener.isListening, library.species.allSatisfy({ !$0.isValidated }) {
                        Text("La biblioteca aún no tiene sonidos validados. Guarda fragmentos o importa una base para empezar a reconocer especies.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }

                    if listener.isListening {
                        Button {
                            captureLive()
                        } label: {
                            Label("Guardar lo que suena ahora", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Divider().padding(.vertical, 4)

                    Button {
                        importing = true
                    } label: {
                        Label(analyzingFile ? "Analizando…" : "Analizar un archivo de audio", systemImage: "doc.badge.ellipsis")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(analyzingFile)

                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
            .navigationTitle("Trino")
            .sheet(item: $teach) { TeachView(captured: $0) }
            .sheet(item: $fileResult) { FileResultView(analysis: $0) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result { Task { await analyzeFile(url) } }
            }
            .alert("Micrófono", isPresented: Binding(get: { listener.errorMessage != nil },
                                                    set: { if !$0 { listener.errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(listener.errorMessage ?? "") }
        }
    }

    private var micButton: some View {
        Button {
            if listener.isListening { listener.stop() } else { Task { await listener.start(library: library) } }
        } label: {
            ZStack {
                Circle()
                    .fill(listener.isListening ? Color.red.opacity(0.15) : Color.accentColor.opacity(0.15))
                    .frame(width: 170, height: 170)
                    .scaleEffect(1 + CGFloat(listener.level) * 0.25)
                    .animation(.easeOut(duration: 0.15), value: listener.level)
                Image(systemName: listener.isListening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(listener.isListening ? .red : .accentColor)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(listener.isListening ? "Dejar de escuchar" : "Empezar a escuchar")
        .padding(.top)
    }

    private func captureLive() {
        let clip = listener.currentClip()
        guard let analysis = FeatureExtractor.analyze(clip) else {
            message = "Aún no hay suficiente sonido grabado."
            return
        }
        guard analysis.snr >= Matcher.minSNR else {
            message = SoundLibrary.LibraryError.tooNoisy(analysis.snr).errorDescription
            return
        }
        message = nil
        teach = CapturedSound(audio: clip, analysis: analysis, source: .microphone,
                              suggestedSpecies: listener.result?.best?.speciesID, animal: listener.animal)
    }

    private func analyzeFile(_ url: URL) async {
        analyzingFile = true
        defer { analyzingFile = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let species = library.species
        let outcome = await Task.detached(priority: .userInitiated) { () -> FileAnalysis? in
            guard let audio = try? AudioIO.loadMono(url), let a = FeatureExtractor.analyze(audio) else { return nil }
            return FileAnalysis(name: url.lastPathComponent, audio: audio, analysis: a,
                                result: Matcher.identify(a.embedding, in: species),
                                animal: FileAnimalClassifier.classify(url))
        }.value
        if let outcome { fileResult = outcome; message = nil } else { message = "No se pudo analizar ese archivo." }
    }
}

struct FileAnalysis: Identifiable {
    let id = UUID()
    let name: String
    let audio: [Float]
    let analysis: FeatureExtractor.Result
    let result: IdentifyResult
    let animal: AnimalGuess?
}

struct FileResultView: View {
    @EnvironmentObject private var library: SoundLibrary
    @Environment(\.dismiss) private var dismiss
    let analysis: FileAnalysis
    @State private var teach: CapturedSound?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text(analysis.name).font(.headline).lineLimit(2)
                    if let animal = analysis.animal { AnimalCard(animal: animal) }
                    if analysis.analysis.snr < Matcher.minSNR {
                        Text(SoundLibrary.LibraryError.tooNoisy(analysis.analysis.snr).errorDescription ?? "")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    ResultCard(result: analysis.result, library: library)
                    Button {
                        teach = CapturedSound(audio: analysis.audio, analysis: analysis.analysis, source: .file,
                                              suggestedSpecies: analysis.result.best?.speciesID, animal: analysis.animal)
                    } label: {
                        Label(analysis.result.best == nil ? "Añadir a la biblioteca" : "Confirmar o corregir",
                              systemImage: "graduationcap.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(analysis.analysis.snr < Matcher.minSNR)
                }
                .padding()
            }
            .navigationTitle("Resultado")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cerrar") { dismiss() } }
            .sheet(item: $teach) { TeachView(captured: $0) }
        }
    }
}

struct AnimalCard: View {
    let animal: AnimalGuess
    var body: some View {
        HStack {
            Image(systemName: animal.isBird ? "bird.fill" : "pawprint.fill").font(.title2)
            VStack(alignment: .leading) {
                Text("Tipo de animal").font(.caption).foregroundStyle(.secondary)
                Text(animal.label).font(.headline)
            }
            Spacer()
            Text("\(Int(animal.confidence * 100)) %").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct ResultCard: View {
    let result: IdentifyResult
    let library: SoundLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let best = result.best {
                Text("Especie").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(best.name).font(.title2.bold())
                    Spacer()
                    QualityBadge(quality: best.quality)
                }
                Text(best.category).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Label("Sonido desconocido", systemImage: "questionmark.circle.fill").font(.title3.bold())
                Text("No coincide con ningún sonido validado de tu biblioteca. Puedes guardarlo como especie nueva: necesitará \(Matcher.minSamples) muestras coherentes para contar.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            let others = result.candidates.filter { $0.id != result.best?.id }
            if !others.isEmpty {
                Divider()
                Text("También se parece a").font(.caption).foregroundStyle(.secondary)
                ForEach(others) { c in
                    HStack {
                        Text(c.name)
                        if !c.validated {
                            Text("en verificación").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.orange.opacity(0.2), in: Capsule())
                        }
                        Spacer()
                        QualityBadge(quality: c.quality)
                    }
                    .font(.subheadline)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct QualityBadge: View {
    let quality: Candidate.Quality
    var body: some View {
        let color: Color = quality == .high ? .green : (quality == .medium ? .yellow : .gray)
        Text(quality.rawValue)
            .font(.caption.bold())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.25), in: Capsule())
    }
}

struct LevelMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.green.gradient).frame(width: geo.size.width * CGFloat(level))
            }
        }
    }
}
