import CoreData
import Foundation

/// Ergänzt bei gespeicherten Titeln einmalig Produktionsländer (Datenmodell v4) und
/// Hauptbesetzung (v5). `nil` heißt „noch nicht abgefragt“; ohne Ergebnis wird "" gespeichert.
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
        request.predicate = NSPredicate(format: "(countries == nil OR %K == nil) AND tmdbID > 0", "cast")
        let titles = (try? context.fetch(request)) ?? []
        guard !titles.isEmpty else { return }

        var updated = 0
        for title in titles where !title.isDeleted {
            guard let info = try? await service.countriesAndCast(tmdbID: Int(title.tmdbID), type: title.kind)
            else { continue }
            if title.countries == nil { title.countries = info.countries.joined(separator: ", ") }
            if title.cast == nil { title.cast = info.cast.joined(separator: ", ") }
            updated += 1
        }
        PersistenceController.shared.save()
        appLog.info("Länder/Besetzung für \(updated) Titel ergänzt")
    }
}
