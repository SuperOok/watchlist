import CloudKit
import UIKit

/// Zeigt den System-Dialog zum Einladen bzw. Verwalten der Freigabe.
@MainActor
final class SharingPresenter: NSObject, UICloudSharingControllerDelegate {
    static let shared = SharingPresenter()

    func present() async throws {
        let persistence = PersistenceController.shared
        let share = try await persistence.shareForPresentation()
        let controller = UICloudSharingController(share: share, container: persistence.ckContainer)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        controller.delegate = self
        Self.topViewController()?.present(controller, animated: true)
    }

    nonisolated func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        appLog.error("Freigabe fehlgeschlagen: \(error.localizedDescription)")
    }

    nonisolated func itemTitle(for csc: UICloudSharingController) -> String? {
        "Unsere Watchlist"
    }

    private static func topViewController() -> UIViewController? {
        let root = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
        var top = root
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
