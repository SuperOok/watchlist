import CloudKit
import SwiftUI
import UIKit

@main
struct WatchlistApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var identity = Identity()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = true
    private let persistence = PersistenceController.shared

    init() {
        AppGroup.migrateLegacyDefaults()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.managedObjectContext, persistence.viewContext)
                .environmentObject(identity)
                .task {
                    await identity.resolve(using: persistence.ckContainer)
                    persistence.currentHousehold()
                    persistence.consolidateIntoSharedHousehold()
                    persistence.mergeDuplicateTitles()
                    await ShareImporter.importPending(identity: identity)
                    await CountryBackfill.run()
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-seedDemo") {
                        DemoData.seed(identity: identity)
                    }
                    #endif
                }
                .overlay {
                    if showSplash {
                        SplashView {
                            withAnimation(.easeInOut(duration: 0.45)) { showSplash = false }
                        }
                        .transition(.opacity)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active, identity.isReady else { return }
                    Task { await ShareImporter.importPending(identity: identity) }
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

/// Nimmt CloudKit-Einladungen entgegen (Link aus Nachrichten/Mail).
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in await PersistenceController.shared.accept(metadata) }
        }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in await PersistenceController.shared.accept(metadata) }
    }
}
