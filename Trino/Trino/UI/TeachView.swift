import SwiftUI

/// Enseñar a la app: asignar lo que se ha oído a una especie existente o crear una nueva.
struct TeachView: View {
    @EnvironmentObject private var library: SoundLibrary
    @Environment(\.dismiss) private var dismiss
    let captured: CapturedSound

    @State private var selection: UUID?
    @State private var creatingNew = false
    @State private var newName = ""
    @State private var category = "Ave"
    @State private var outcome: SoundLibrary.AddOutcome?
    @State private var error: String?

    static let categories = ["Ave", "Mamífero", "Anfibio", "Insecto", "Reptil", "Otro"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Calidad (señal/ruido)", value: String(format: "%.1f dB", captured.analysis.snr))
                    LabeledContent("Sonido útil", value: String(format: "%.1f s", captured.analysis.activeSeconds))
                    if let animal = captured.animal {
                        LabeledContent("Tipo detectado", value: animal.label)
                    }
                }
                Section("¿Qué es?") {
                    Toggle("Es una especie nueva", isOn: $creatingNew)
                    if creatingNew {
                        TextField("Nombre (p. ej. Mirlo común)", text: $newName)
                        Picker("Categoría", selection: $category) {
                            ForEach(Self.categories, id: \.self) { Text($0) }
                        }
                    } else if library.species.isEmpty {
                        Text("Tu biblioteca está vacía: crea la primera especie.").foregroundStyle(.secondary)
                    } else {
                        Picker("Especie", selection: $selection) {
                            Text("Elige…").tag(UUID?.none)
                            ForEach(library.sortedSpecies) { s in
                                Text(s.isValidated ? s.name : "\(s.name) (\(s.samples.count)/\(Matcher.minSamples))")
                                    .tag(UUID?.some(s.id))
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                }
                Section {
                    Text("Cada sonido necesita al menos \(Matcher.minSamples) muestras parecidas entre sí para contar. Si una muestra es distinta a las demás, se elimina automáticamente.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Enseñar sonido")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar", action: save).disabled(!canSave)
                }
            }
            .onAppear {
                selection = captured.suggestedSpecies
                creatingNew = library.species.isEmpty
                if captured.animal?.isBird == false { category = "Otro" }
            }
            .alert("Biblioteca", isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil; dismiss() } })) {
                Button("OK") {}
            } message: {
                Text(outcome?.message ?? "")
            }
        }
    }

    private var canSave: Bool {
        creatingNew ? !newName.trimmingCharacters(in: .whitespaces).isEmpty : selection != nil
    }

    private func save() {
        let target: UUID
        if creatingNew {
            target = library.createSpecies(name: newName, category: category).id
        } else if let selection {
            target = selection
        } else { return }
        do {
            outcome = try library.addSample(audio: captured.audio, analysis: captured.analysis,
                                            to: target, source: creatingNew ? captured.source : .confirmed)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
