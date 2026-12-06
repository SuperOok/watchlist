import CloudKit
import CoreData
import UIKit

/// Beobachtet die CloudKit-Spiegelung (Einrichtung, Import, Export) und
/// übersetzt Fehler in verständliche Meldungen.
@MainActor
final class SyncMonitor: ObservableObject {
    static let shared = SyncMonitor()

    @Published private(set) var lastImport: Date?
    @Published private(set) var lastExport: Date?
    @Published private(set) var setupError: String?
    @Published private(set) var importError: String?
    @Published private(set) var exportError: String?
    /// Fehler beim Hoch- oder Herunterladen; ein erfolgreicher Download hebt
    /// einen Upload-Fehler nicht auf (und umgekehrt).
    var lastError: String? { exportError ?? importError }
    @Published private(set) var isSyncing = false

    private var running: Set<UUID> = []
    private var observer: NSObjectProtocol?
    private let defaults = UserDefaults.standard

    var lastSync: Date? { [lastImport, lastExport].compactMap { $0 }.max() }
    var isHealthy: Bool { setupError == nil && lastError == nil }

    private init() {
        lastImport = defaults.object(forKey: "sync.lastImport") as? Date
        lastExport = defaults.object(forKey: "sync.lastExport") as? Date
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    private func handle(_ event: NSPersistentCloudKitContainer.Event) {
        if event.endDate == nil {
            running.insert(event.identifier)
        } else {
            running.remove(event.identifier)
        }
        isSyncing = !running.isEmpty
        guard let end = event.endDate else { return }

        if let error = event.error {
            let message = Self.describe(error)
            switch event.type {
            case .setup: setupError = message
            case .import: importError = message
            case .export: exportError = message
            @unknown default: importError = message
            }
            appLog.error("CloudKit \(String(describing: event.type)) fehlgeschlagen: \(error.localizedDescription)")
            return
        }
        switch event.type {
        case .setup:
            setupError = nil
        case .import:
            lastImport = end
            importError = nil
            defaults.set(end, forKey: "sync.lastImport")
        case .export:
            lastExport = end
            exportError = nil
            defaults.set(end, forKey: "sync.lastExport")
        @unknown default:
            break
        }
    }

    /// Stößt einen Abgleich an: eigene Änderungen werden hochgeladen,
    /// und die Spiegelung prüft auf neue Daten vom Server.
    func syncNow() {
        PersistenceController.shared.pingHousehold()
        PersistenceController.shared.consolidateIntoSharedHousehold()
        PersistenceController.shared.mergeDuplicateTitles()
        // Die CloudKit-Spiegelung holt Änderungen beim Aktivieren der App ab;
        // dieselbe Benachrichtigung löst den Import auch manuell aus.
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
    }

    func report(_ error: Error) {
        importError = Self.describe(error)
    }

    /// Verständliche deutsche Meldung für CloudKit-/Core-Data-Fehler.
    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        let text = "\(ns) \(ns.userInfo)"
        let ckCode = (error as? CKError)?.code ?? (ns.userInfo[NSUnderlyingErrorKey] as? CKError)?.code

        if ckCode == .badContainer || text.contains("Bad Container") || text.contains("1014") {
            return "iCloud ist für diese App noch nicht bereit (neuer Container). In einigen Minuten die App komplett schließen und neu öffnen."
        }
        if ckCode == .notAuthenticated || ns.code == 134400 || text.contains("NoAccount") {
            return "Auf diesem iPhone ist kein iCloud-Konto angemeldet."
        }
        if ckCode == .networkUnavailable || ckCode == .networkFailure || ns.domain == NSURLErrorDomain {
            return "Keine Verbindung zum Internet. Der Abgleich läuft automatisch weiter, sobald das iPhone online ist."
        }
        if ckCode == .quotaExceeded {
            return "Der iCloud-Speicher ist voll."
        }
        if text.contains("extended-share-access") || text.contains("one time links") {
            return "Die Freigabe nutzt Einmal-Links, die diese App-Version nicht unterstützt. Bitte die neueste Version installieren."
        }
        if ckCode == .participantMayNeedVerification {
            return "Die Einladung muss erst angenommen werden."
        }
        if ckCode == .serviceUnavailable || ckCode == .requestRateLimited || ckCode == .zoneBusy {
            return "iCloud ist gerade ausgelastet. Der Abgleich wird automatisch wiederholt."
        }
        return ns.localizedDescription
    }
}
