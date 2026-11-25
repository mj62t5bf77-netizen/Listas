import SwiftUI
import UIKit
import UserNotifications

@main
struct SigiloApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if let messenger = appDelegate.messenger {
                    RootView()
                        .environmentObject(messenger)
                        .environmentObject(lock)
                } else {
                    ContentUnavailableView("No se pudo abrir el almacén seguro",
                                           systemImage: "lock.trianglebadge.exclamationmark",
                                           description: Text("Desbloquea el iPhone y vuelve a abrir la app."))
                }
                // Tapa la pantalla en el selector de apps y mientras está bloqueada.
                if scenePhase != .active || lock.isLocked {
                    LockScreen().environmentObject(lock)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    lock.lock()
                    MediaVault.purgeTemporaryPlaintext()
                case .active:
                    lock.autoPrompt()
                    Task { await appDelegate.messenger?.sync() }
                default: break
                }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    lazy var messenger: Messenger? = try? Messenger()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        application.registerForRemoteNotifications()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        return true
    }

    /// Notificación silenciosa de CloudKit: descarga y descifra en segundo plano.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await messenger?.sync()
        return .newData
    }
}

struct RootView: View {
    @EnvironmentObject private var messenger: Messenger

    var body: some View {
        if messenger.db.displayName.isEmpty {
            OnboardingView()
        } else {
            ContactsView()
                .task {
                    // Sondeo de respaldo por si alguna notificación no llega.
                    while !Task.isCancelled {
                        await messenger.sync()
                        try? await Task.sleep(for: .seconds(15))
                    }
                }
        }
    }
}
