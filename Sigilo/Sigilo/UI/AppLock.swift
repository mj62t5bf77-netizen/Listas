import SwiftUI
import LocalAuthentication

/// Bloqueo de la app con Face ID / Touch ID / código del iPhone.
@MainActor
final class AppLock: ObservableObject {
    @Published private(set) var isLocked = true
    @Published var failed = false
    private var authenticating = false
    private var shouldAutoPrompt = true

    func lock() {
        isLocked = true
        shouldAutoPrompt = true
    }

    /// Pide Face ID automáticamente una sola vez por cada vuelta desde segundo plano
    /// (si la persona cancela, no se repite en bucle).
    func autoPrompt() {
        guard shouldAutoPrompt else { return }
        shouldAutoPrompt = false
        unlock()
    }

    func unlock() {
        guard isLocked, !authenticating else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "Usar código"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Sin código en el iPhone no hay protección real: se avisa en la pantalla de bloqueo.
            failed = true
            return
        }
        authenticating = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Desbloquear tus mensajes") { ok, _ in
            Task { @MainActor in
                self.authenticating = false
                self.isLocked = !ok
                self.failed = !ok
            }
        }
    }
}

struct LockScreen: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text("Sigilo").font(.largeTitle.bold())
                if lock.isLocked {
                    if lock.failed {
                        Text("Configura un código en el iPhone (Ajustes → Face ID y código) para proteger la app.")
                            .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    Button("Desbloquear") { lock.unlock() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(32)
        }
        .onAppear { lock.autoPrompt() }
    }
}
