#if DEBUG
import CoreData

/// Beispieldaten für Simulator-Tests (Startargument `-seedDemo`).
@MainActor
enum DemoData {
    static func seed(identity: Identity) {
        let p = PersistenceController.shared
        let ctx = p.viewContext
        let count = (try? ctx.count(for: WatchTitle.fetchRequest())) ?? 0
        guard count == 0 else { return }

        func draft(_ name: String, _ type: MediaType, _ year: String, _ genres: String, _ providers: [String],
                   _ runtime: Int, _ imdb: String, _ rt: String, _ summary: String) -> TitleDraft {
            var d = TitleDraft(name: name)
            d.mediaType = type
            d.year = year
            d.genres = genres
            d.providers = providers
            d.runtimeMinutes = runtime
            d.seasons = type == .series ? 2 : 0
            d.imdbRating = imdb
            d.rtRating = rt
            d.summary = summary
            return d
        }

        // Eigene Titel
        p.addTitle(draft("Severance", .series, "2022", "Drama, Mystery", ["Apple TV+"], 55, "8.7", "96%",
                         "Angestellte trennen ihr Arbeits- und Privatgedächtnis chirurgisch."), by: identity)
        let mine = p.addTitle(draft("Dune: Part Two", .movie, "2024", "Science-Fiction, Abenteuer", ["Prime Video"], 166, "8.5", "92%",
                                    "Paul Atreides verbündet sich mit den Fremen."), by: identity)

        // Titel der Partnerin/des Partners (simuliert über fremde memberID)
        let partner = PartnerStub()
        let partnerTitles = [
            draft("The Bear", .series, "2022", "Komödie, Drama", ["Disney+"], 30, "8.5", "99%",
                  "Ein Spitzenkoch übernimmt den Sandwichladen seines verstorbenen Bruders."),
            draft("Past Lives", .movie, "2023", "Drama, Romanze", ["Netflix"], 106, "7.8", "95%",
                  "Zwei Kindheitsfreunde begegnen sich nach Jahrzehnten wieder."),
            draft("Dark", .series, "2017", "Krimi, Mystery, Science-Fiction", ["Netflix"], 55, "8.7", "95%",
                  "Das Verschwinden zweier Kinder legt die Geheimnisse von vier Familien in Winden offen."),
        ]
        for d in partnerTitles {
            let t = p.addTitle(d, by: identity)
            t.addedByID = partner.memberID
            t.addedByName = partner.displayName
            if let v = t.vote(of: identity.memberID) {
                v.memberID = partner.memberID
                v.memberName = partner.displayName
            }
        }
        p.save()

        // Partner sagt Ja zu "Dune" → Match; ein Titel bereits gesehen
        let vote = Vote(context: ctx)
        if let store = mine.objectID.persistentStore { ctx.assign(vote, to: store) }
        vote.id = UUID()
        vote.memberID = partner.memberID
        vote.memberName = partner.displayName
        vote.decision = Decision.yes.rawValue
        vote.stars = 4
        vote.title = mine
        p.save()
    }

    private struct PartnerStub {
        let memberID = "demo-partner"
        let displayName = "Alex"
    }
}
#endif
