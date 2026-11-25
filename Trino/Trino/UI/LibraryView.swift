import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: SoundLibrary
    @State private var importing = false
    @State private var progress: Double?
    @State private var report: String?
    @State private var showNew = false

    var body: some View {
        NavigationStack {
            List {
                if let progress {
                    ProgressView("Importando base de sonidos…", value: progress)
                }
                let validated = library.sortedSpecies.filter(\.isValidated)
                let pending = library.sortedSpecies.filter { !$0.isValidated }
                if !validated.isEmpty {
                    Section("Validados (\(validated.count))") {
                        ForEach(validated) { s in NavigationLink(value: s.id) { SpeciesRow(species: s) } }
                            .onDelete { delete($0, from: validated) }
                    }
                }
                if !pending.isEmpty {
                    Section {
                        ForEach(pending) { s in NavigationLink(value: s.id) { SpeciesRow(species: s) } }
                            .onDelete { delete($0, from: pending) }
                    } header: {
                        Text("En verificación (\(pending.count))")
                    } footer: {
                        Text("Necesitan \(Matcher.minSamples) muestras coherentes para usarse en el reconocimiento.")
                    }
                }
            }
            .overlay {
                if library.species.isEmpty && progress == nil {
                    ContentUnavailableView {
                        Label("Biblioteca vacía", systemImage: "bird")
                    } description: {
                        Text("Importa una base de sonidos (carpetas por especie o archivos con el nombre de la especie) o guarda lo que escuches.")
                    } actions: {
                        Button("Importar base") { importing = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Biblioteca")
            .navigationDestination(for: UUID.self) { SpeciesDetailView(speciesID: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showNew = true } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }
                        .disabled(progress != nil)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .folder],
                          allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                Task {
                    progress = 0
                    let r = await library.importBase(urls) { p in Task { @MainActor in progress = p } }
                    progress = nil
                    report = r.summary
                }
            }
            .alert("Importación", isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
                Button("OK") {}
            } message: { Text(report ?? "") }
            .sheet(isPresented: $showNew) { NewSpeciesView() }
        }
    }

    private func delete(_ offsets: IndexSet, from list: [Species]) {
        offsets.map { list[$0].id }.forEach(library.deleteSpecies)
    }
}

private struct SpeciesRow: View {
    let species: Species
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(species.name).font(.headline)
                Text(species.category).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if species.isValidated {
                Label("\(species.samples.count)", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green).font(.subheadline)
            } else {
                Text("\(species.samples.count)/\(Matcher.minSamples)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.orange)
            }
        }
    }
}

private struct NewSpeciesView: View {
    @EnvironmentObject private var library: SoundLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "Ave"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nombre", text: $name)
                Picker("Categoría", selection: $category) {
                    ForEach(TeachView.categories, id: \.self) { Text($0) }
                }
                Text("Después añade al menos \(Matcher.minSamples) muestras desde la ficha de la especie.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Nueva especie")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Crear") {
                        library.createSpecies(name: name, category: category)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct SpeciesDetailView: View {
    @EnvironmentObject private var library: SoundLibrary
    let speciesID: UUID
    @State private var importing = false
    @State private var recording = false
    @State private var message: String?
    @State private var editing = false
    @StateObject private var player = SamplePlayer()

    var body: some View {
        if let species = library.species(id: speciesID) {
            List {
                Section {
                    LabeledContent("Estado", value: species.isValidated ? "Validado" : "Faltan \(species.missing) muestras")
                    LabeledContent("Categoría", value: species.category)
                    if species.samples.count >= 2 {
                        LabeledContent("Coherencia", value: String(format: "%.2f", Matcher.spread(species)))
                    }
                }
                Section {
                    ForEach(Array(species.samples.enumerated()), id: \.element.id) { i, sample in
                        HStack {
                            Button {
                                player.toggle(library.sampleURL(sample))
                            } label: {
                                Image(systemName: player.playing == library.sampleURL(sample) ? "stop.circle.fill" : "play.circle.fill")
                                    .font(.title2)
                            }
                            .buttonStyle(.plain)
                            VStack(alignment: .leading) {
                                Text("Muestra \(i + 1)")
                                Text("\(sample.addedAt.formatted(date: .abbreviated, time: .shortened)) · \(sourceText(sample.source)) · \(String(format: "%.0f dB", sample.snr))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { species.samples[$0].id }.forEach { library.deleteSample($0, from: speciesID) }
                    }
                } header: {
                    Text("Muestras (\(species.samples.count))")
                }
                Section {
                    Button { recording = true } label: { Label("Grabar muestra", systemImage: "mic.badge.plus") }
                    Button { importing = true } label: { Label("Añadir desde archivos", systemImage: "doc.badge.plus") }
                }
                if let message {
                    Section { Text(message).font(.footnote) }
                }
            }
            .navigationTitle(species.name)
            .toolbar { Button("Editar") { editing = true } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                Task { await addFiles(urls) }
            }
            .sheet(isPresented: $recording) {
                RecordSampleView { audio, analysis in
                    do {
                        message = try library.addSample(audio: audio, analysis: analysis, to: speciesID, source: .microphone).message
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $editing) { EditSpeciesView(species: species) }
            .onDisappear { player.stop() }
        } else {
            ContentUnavailableView("Especie eliminada", systemImage: "trash")
        }
    }

    private func sourceText(_ s: Sample.Source) -> String {
        switch s {
        case .microphone: return "micrófono"
        case .file: return "archivo"
        case .confirmed: return "confirmada"
        }
    }

    private func addFiles(_ urls: [URL]) async {
        var messages: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            let analyzed = await Task.detached { () -> ([Float], FeatureExtractor.Result)? in
                guard let audio = try? AudioIO.loadMono(url), let r = FeatureExtractor.analyze(audio) else { return nil }
                return (audio, r)
            }.value
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard let pair = analyzed else { messages.append("\(url.lastPathComponent): no se pudo leer."); continue }
            do {
                messages.append(try library.addSample(audio: pair.0, analysis: pair.1, to: speciesID, source: .file).message)
            } catch {
                messages.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        message = messages.last
    }
}

private struct EditSpeciesView: View {
    @EnvironmentObject private var library: SoundLibrary
    @Environment(\.dismiss) private var dismiss
    let species: Species
    @State private var name = ""
    @State private var category = "Ave"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nombre", text: $name)
                Picker("Categoría", selection: $category) {
                    ForEach(TeachView.categories, id: \.self) { Text($0) }
                }
            }
            .navigationTitle("Editar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        library.rename(species.id, to: name, category: category)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { name = species.name; category = species.category }
        }
    }
}

/// Graba una muestra con el micrófono y la analiza.
struct RecordSampleView: View {
    @Environment(\.dismiss) private var dismiss
    let onDone: ([Float], FeatureExtractor.Result) -> Void
    @State private var recorder: AVAudioRecorder?
    @State private var elapsed: TimeInterval = 0
    @State private var error: String?
    @State private var url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    private let tick = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 24) {
            Text(recorder == nil ? "Pulsa para grabar (3–15 s)" : String(format: "Grabando… %.1f s", elapsed))
                .font(.headline)
            Button {
                if recorder == nil { Task { await start() } } else { finish() }
            } label: {
                Image(systemName: recorder == nil ? "record.circle" : "stop.circle.fill")
                    .font(.system(size: 80)).foregroundStyle(.red)
            }
            if let error { Text(error).foregroundStyle(.red).font(.footnote).multilineTextAlignment(.center) }
            Button("Cancelar") { recorder?.stop(); dismiss() }
        }
        .padding()
        .presentationDetents([.medium])
        .onReceive(tick) { _ in
            elapsed = recorder?.currentTime ?? 0
            if elapsed >= 15 { finish() }
        }
        .onDisappear { try? FileManager.default.removeItem(at: url) }
    }

    private func start() async {
        guard await AVAudioApplication.requestRecordPermission() else { error = "Permite el micrófono en Ajustes."; return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement)
            try AVAudioSession.sharedInstance().setActive(true)
            let r = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: FeatureExtractor.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
            ])
            r.record()
            recorder = r
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func finish() {
        guard let r = recorder else { return }
        r.stop()
        recorder = nil
        do {
            let audio = try AudioIO.loadMono(url)
            guard audio.count >= Int(FeatureExtractor.sampleRate) else { throw AudioIO.AudioError.tooShort }
            guard let analysis = FeatureExtractor.analyze(audio) else { throw SoundLibrary.LibraryError.analysisFailed }
            onDone(audio, analysis)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

@MainActor
final class SamplePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing: URL?
    private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if playing == url { stop(); return }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self
        p.play()
        player = p
        playing = url
    }

    func stop() {
        player?.stop()
        player = nil
        playing = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

struct HistoryView: View {
    @EnvironmentObject private var library: SoundLibrary

    var body: some View {
        NavigationStack {
            List(library.log) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.text)
                    Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .overlay {
                if library.log.isEmpty {
                    ContentUnavailableView("Sin actividad", systemImage: "clock",
                                           description: Text("Aquí verás las validaciones y las muestras descartadas por ser distintas."))
                }
            }
            .navigationTitle("Historial")
        }
    }
}
