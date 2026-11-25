import SwiftUI
import AVKit

/// Foto cifrada: se descifra solo en memoria, nunca se escribe en claro en el disco.
struct EncryptedImageView: View {
    let attachment: StoredAttachment
    @State private var image: UIImage?
    @State private var failed = false
    @State private var fullScreen = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: 240, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .onTapGesture { fullScreen = true }
            } else if failed {
                Label("Adjunto dañado", systemImage: "exclamationmark.triangle")
            } else {
                ProgressView().frame(width: 200, height: 150)
            }
        }
        .task(id: attachment.vaultFile) {
            let att = attachment
            let result = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let data = try? FileCipher.decrypt(file: MediaVault.url(for: att.vaultFile), key: att.key) else { return nil }
                return UIImage(data: data)
            }.value
            image = result
            failed = result == nil
        }
        .fullScreenCover(isPresented: $fullScreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                CloseButton { fullScreen = false }
            }
        }
    }
}

/// Vídeo cifrado: se descifra a un temporal protegido solo mientras se reproduce.
struct EncryptedVideoView: View {
    let attachment: StoredAttachment
    @State private var playing: URL?
    @State private var working = false

    var body: some View {
        Button {
            Task { await open() }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.85))
                    .frame(width: 220, height: 140)
                if working {
                    ProgressView().tint(.white)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "play.circle.fill").font(.system(size: 44))
                        if let d = attachment.duration { Text(Self.format(d)).font(.caption) }
                    }
                    .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .fullScreenCover(item: Binding(get: { playing.map(PlayableURL.init) }, set: { playing = $0?.url })) { item in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                VideoPlayer(player: AVPlayer(url: item.url))
                CloseButton { playing = nil }
            }
            .onDisappear { try? FileManager.default.removeItem(at: item.url) }
        }
    }

    private func open() async {
        working = true
        defer { working = false }
        let att = attachment
        let dest = MediaVault.tempDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
            (try? FileCipher.decrypt(file: MediaVault.url(for: att.vaultFile), to: dest, key: att.key)) != nil
        }.value
        if ok { playing = dest }
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct PlayableURL: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Nota de voz cifrada: se descifra en memoria y se reproduce con AVAudioPlayer.
struct EncryptedAudioView: View {
    let attachment: StoredAttachment
    let tint: Color
    @StateObject private var player = AudioPlayback()

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.toggle(attachment)
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
            }
            .buttonStyle(.plain)
            ProgressView(value: player.progress).frame(width: 110).tint(tint)
            Text(EncryptedVideoView.format(attachment.duration ?? 0)).font(.caption.monospacedDigit())
        }
        .onDisappear { player.stop() }
    }
}

@MainActor
final class AudioPlayback: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var progress: Double = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func toggle(_ attachment: StoredAttachment) {
        if isPlaying { stop(); return }
        if player == nil {
            guard let data = try? FileCipher.decrypt(file: MediaVault.url(for: attachment.vaultFile), key: attachment.key),
                  let p = try? AVAudioPlayer(data: data) else { return }
            p.delegate = self
            player = p
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
        isPlaying = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.player, p.duration > 0 else { return }
                self.progress = p.currentTime / p.duration
            }
        }
    }

    func stop() {
        player?.pause()
        timer?.invalidate()
        timer = nil
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stop()
            self.progress = 0
            self.player?.currentTime = 0
        }
    }
}

struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 32))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.5))
        }
        .padding()
    }
}
