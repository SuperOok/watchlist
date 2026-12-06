import CoreData
import Foundation

/// Ergänzt bei gespeicherten Titeln einmalig die Produktionsländer (Datenmodell v4).
/// `countries == nil` heißt „noch nicht abgefragt“; ohne Ergebnis wird "" gespeichert.
@MainActor
enum CountryBackfill {
    private static var running = false

    static func run() async {
        let service = MetadataService.current
        guard service.hasTMDB, !running else { return }
        running = true
        defer { running = false }

        let context = PersistenceController.shared.viewContext
        let request = WatchTitle.fetchRequest()
        request.predicate = NSPredicate(format: "countries == nil AND tmdbID > 0")
        let titles = (try? context.fetch(request)) ?? []
        guard !titles.isEmpty else { return }

        var updated = 0
        for title in titles where !title.isDeleted {
            guard let countries = try? await service.countries(tmdbID: Int(title.tmdbID), type: title.kind) else { continue }
            title.countries = countries.joined(separator: ", ")
            updated += 1
        }
        PersistenceController.shared.save()
        appLog.info("Produktionsländer für \(updated) Titel ergänzt")
    }
}
