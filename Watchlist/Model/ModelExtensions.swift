import CoreData
import Foundation

/// Entscheidung einer Person zu einem Titel, den die andere Person hinzugefügt hat.
enum Decision: Int16 {
    case undecided = 0
    case yes = 1
    case no = 2
    /// Kennt die Person schon – landet in ihrem Archiv „Schon gesehen“.
    case seen = 3
}

extension Vote {
    var decisionValue: Decision { Decision(rawValue: decision) ?? .undecided }
}

extension WatchTitle {
    var displayName: String { (name?.isEmpty == false ? name : nil) ?? "Ohne Titel" }
    var kind: MediaType { MediaType(rawValue: mediaType ?? "") ?? .movie }
    var genreList: [String] { splitList(genres) }
    var countryList: [String] { splitList(countries) }
    var castList: [String] { splitList(cast) }
    var providerList: [String] { splitList(providers) }
    var voteList: [Vote] { (votes as? Set<Vote>).map(Array.init) ?? [] }
    var tmdbKeyValue: String? { tmdbID > 0 ? tmdbKey(kind, Int(tmdbID)) : nil }

    func vote(of memberID: String) -> Vote? {
        voteList.first { $0.memberID == memberID }
    }

    func decision(of memberID: String) -> Decision {
        vote(of: memberID)?.decisionValue ?? .undecided
    }

    /// Stimme der anderen Person (bei zwei Personen eindeutig).
    func otherVote(than memberID: String) -> Vote? {
        voteList.first { $0.memberID != memberID }
    }

    /// Stimme der Person, die den Titel vorgeschlagen hat.
    var adderVote: Vote? { addedByID.flatMap { vote(of: $0) } }

    /// Alle Personen, die den Titel sehen wollen.
    var yesVoters: Set<String> {
        Set(voteList.filter { $0.decisionValue == .yes }.compactMap(\.memberID))
    }

    /// Beide wollen den Titel sehen → gemeinsame Watchlist.
    var isMatched: Bool { yesVoters.count >= 2 }

    /// Niemand will den Titel (mehr) sehen – er liegt nur in Archiven.
    var isArchiveOnly: Bool { yesVoters.isEmpty }

    func hasSeen(_ memberID: String) -> Bool { decision(of: memberID) == .seen }
    func hasRejected(_ memberID: String) -> Bool { decision(of: memberID) == .no }

    /// Erscheint in den Vorschlägen: jemand anderes will ihn sehen, ich habe noch nicht entschieden.
    func needsDecision(by memberID: String) -> Bool {
        !watched && decision(of: memberID) == .undecided && yesVoters.contains { $0 != memberID }
    }

    /// Vorschlagende Person ist, wer „will ich sehen“ gesagt hat (bevorzugt die bisherige).
    func updateProposer(preferring memberID: String? = nil, name: String? = nil) {
        if adderVote?.decisionValue == .yes { return }
        if let memberID, decision(of: memberID) == .yes {
            addedByID = memberID
            addedByName = name ?? vote(of: memberID)?.memberName
            addedAt = .now
        } else if let other = voteList.first(where: { $0.decisionValue == .yes }) {
            addedByID = other.memberID
            addedByName = other.memberName
        }
    }

    /// Bewertung zum Sortieren: eigene bzw. Durchschnitt aller abgegebenen Sterne.
    func rating(of memberID: String?) -> Double {
        if let memberID { return Double(vote(of: memberID)?.stars ?? 0) }
        let stars = voteList.map(\.stars).filter { $0 > 0 }
        return stars.isEmpty ? 0 : Double(stars.reduce(0, +)) / Double(stars.count)
    }

    /// Wie sehr eine Person den Titel sehen will (1–5, 0 = noch nicht angegeben).
    func interest(of memberID: String) -> Int16 { vote(of: memberID)?.interest ?? 0 }

    /// Gemeinsamer Must-See-Score (0–100), sobald alle, die ihn sehen wollen, ihre Vorfreude angegeben haben.
    /// Geometrisches Mittel: Beide müssen wirklich wollen – 5 + 5 = 100, 4 + 4 = 80, 5 + 1 = 45.
    var mustSeeScore: Int? {
        let values = voteList.filter { $0.decisionValue == .yes }.map { Double($0.interest) }
        guard values.count >= 2, values.allSatisfy({ $0 > 0 }) else { return nil }
        let product = values.reduce(1, *)
        return Int((20 * pow(product, 1 / Double(values.count))).rounded())
    }

    func ratedAt(of memberID: String?) -> Date? {
        if let memberID { return vote(of: memberID)?.ratedAt }
        return voteList.compactMap(\.ratedAt).max()
    }

    var posterLink: URL? { posterURL.flatMap(URL.init(string:)) }

    var trailerLink: URL? {
        if let s = trailerURL, !s.isEmpty, let url = URL(string: s) { return url }
        return Formatting.trailerSearchURL(name: displayName, year: year ?? "")
    }

    var hasDirectTrailer: Bool { !(trailerURL ?? "").isEmpty }

    var runtimeText: String? {
        Formatting.runtime(minutes: Int(runtimeMinutes), seasons: Int(seasons), kind: kind)
    }

    var metaLine: String { Formatting.metaLine(year: year, countries: countryList, kind: kind, genres: genreList) }

    func statusText(me: String, partner: String) -> String? {
        if watched { return nil }
        if isMatched { return "Match" }
        let other = otherVote(than: me)?.decisionValue ?? .undecided
        switch decision(of: me) {
        case .yes:
            switch other {
            case .no: return "\(partner) möchte nicht"
            case .seen: return "\(partner) hat ihn schon gesehen"
            default: return "Wartet auf \(partner)"
            }
        case .no: return "Abgelehnt"
        case .seen: return "Schon gesehen"
        case .undecided: return other == .yes ? "Neuer Vorschlag" : nil
        }
    }
}

enum Partner {
    /// Name der anderen Person, abgeleitet aus vorhandenen Einträgen.
    static func name<S: Sequence>(from titles: S, me: String) -> String where S.Element == WatchTitle {
        for t in titles {
            if t.addedByID != me, let n = t.addedByName, !n.isEmpty { return n }
            for v in t.voteList where v.memberID != me {
                if let n = v.memberName, !n.isEmpty { return n }
            }
        }
        return "Partner:in"
    }
}

extension TitleDraft {
    init(from t: WatchTitle) {
        self.init(name: t.name ?? "")
        mediaType = t.kind
        year = t.year ?? ""
        genres = t.genres ?? ""
        countries = t.countries ?? ""
        cast = t.cast ?? ""
        providers = t.providerList
        runtimeMinutes = Int(t.runtimeMinutes)
        seasons = Int(t.seasons)
        imdbRating = t.imdbRating ?? ""
        rtRating = t.rtRating ?? ""
        trailerURL = t.trailerURL ?? ""
        summary = t.summary ?? ""
        posterURL = t.posterURL ?? ""
        tmdbID = Int(t.tmdbID)
        imdbID = t.imdbID ?? ""
    }

    func apply(to t: WatchTitle) {
        t.name = name.trimmingCharacters(in: .whitespaces)
        t.mediaType = mediaType.rawValue
        t.year = year
        t.genres = splitList(genres).joined(separator: ", ")
        // Leerer Wert heißt „unbekannt“; nil bleibt für noch nicht abgefragte Titel reserviert.
        if !countries.isEmpty || t.countries != nil { t.countries = splitList(countries).joined(separator: ", ") }
        if !cast.isEmpty || t.cast != nil { t.cast = splitList(cast).joined(separator: ", ") }
        t.providers = providers.joined(separator: ", ")
        t.runtimeMinutes = Int32(runtimeMinutes)
        t.seasons = Int16(seasons)
        t.imdbRating = imdbRating
        t.rtRating = rtRating
        t.trailerURL = trailerURL.trimmingCharacters(in: .whitespaces)
        t.summary = summary
        t.posterURL = posterURL
        t.tmdbID = Int64(tmdbID)
        t.imdbID = imdbID
    }
}
