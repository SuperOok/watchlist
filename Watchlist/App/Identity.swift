import CloudKit
import Foundation

/// Wer benutzt dieses Gerät? Die ID stammt aus dem iCloud-Benutzerdatensatz
/// (stabil über Neuinstallationen), ersatzweise aus einer lokalen UUID.
@MainActor
final class Identity: ObservableObject {
    private enum Key {
        static let memberID = "memberID"
        static let displayName = "displayName"
    }

    @Published private(set) var memberID: String
    @Published var displayName: String {
        didSet { UserDefaults.standard.set(displayName, forKey: Key.displayName) }
    }

    var isReady: Bool { !memberID.isEmpty }

    init() {
        memberID = UserDefaults.standard.string(forKey: Key.memberID) ?? ""
        displayName = UserDefaults.standard.string(forKey: Key.displayName) ?? ""
    }

    func resolve(using container: CKContainer) async {
        guard memberID.isEmpty else { return }
        var resolved: String?
        if FileManager.default.ubiquityIdentityToken != nil {
            resolved = try? await container.userRecordID().recordName
        }
        let id = resolved ?? UUID().uuidString
        UserDefaults.standard.set(id, forKey: Key.memberID)
        memberID = id
    }
}
