import SwiftUI

@main
struct TrinoApp: App {
    @StateObject private var library = SoundLibrary()
    @StateObject private var listener = LiveListener()

    var body: some Scene {
        WindowGroup {
            TabView {
                ListenView()
                    .tabItem { Label("Escuchar", systemImage: "waveform") }
                LibraryView()
                    .tabItem { Label("Biblioteca", systemImage: "books.vertical") }
                HistoryView()
                    .tabItem { Label("Historial", systemImage: "clock") }
            }
            .environmentObject(library)
            .environmentObject(listener)
        }
    }
}

/// Lo que se ha oído (en directo o desde un archivo) y está listo para enseñar a la app.
struct CapturedSound: Identifiable {
    let id = UUID()
    let audio: [Float]
    let analysis: FeatureExtractor.Result
    let source: Sample.Source
    var suggestedSpecies: UUID?
    var animal: AnimalGuess?
}
