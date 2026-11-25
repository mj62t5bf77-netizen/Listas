import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var messenger: Messenger
    @State private var name = ""

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
            Text("Sigilo").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 10) {
                Label("Cifrado de extremo a extremo con Double Ratchet", systemImage: "key.fill")
                Label("Tus claves se crean y se quedan en este iPhone", systemImage: "iphone")
                Label("Solo hablas con quien escaneas en persona", systemImage: "qrcode.viewfinder")
                Label("El servidor nunca ve el contenido ni el remitente", systemImage: "eye.slash.fill")
            }
            .font(.subheadline)
            Spacer()
            TextField("Tu nombre (solo lo verán tus contactos)", text: $name)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.words)
            Button {
                messenger.setDisplayName(name)
            } label: {
                Text("Empezar").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(24)
    }
}
