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
    var providerList: [String] { splitList(providers) }
    var voteList: [Vote] { (votes as? Set<Vote>).map(Array.init) ?? [] }
    var tmdbKeyValue: String? { tmdbID > 0 ? tmdbKey(kind, Int(tmdbID)) : nil }

    func vote(of memberID: String) -> Vote? {
        voteList.first { $0.memberID == memberID }
    }

    /// Die Stimme der Person, die den Titel *nicht* hinzugefügt hat.
    var partnerVote: Vote? {
        voteList.first { $0.memberID != addedByID }
    }

    /// Stimme der Person, die den Titel hinzugefügt hat.
    var adderVote: Vote? { addedByID.flatMap { vote(of: $0) } }

    /// Nur als „schon gesehen“ abgelegt (z. B. aus Entdecken) – kein Vorschlag an die andere Person.
    var isArchiveOnly: Bool { adderVote?.decisionValue == .seen }

    /// Beide wollen den Titel sehen → gemeinsame Watchlist.
    var isMatched: Bool { !isArchiveOnly && partnerVote?.decisionValue == .yes }

    func hasSeen(_ memberID: String) -> Bool { vote(of: memberID)?.decisionValue == .seen }

    func needsDecision(by memberID: String) -> Bool {
        !watched && !isArchiveOnly && addedByID != memberID
            && (vote(of: memberID)?.decisionValue ?? .undecided) == .undecided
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

    var metaLine: String { Formatting.metaLine(year: year, kind: kind, genres: genreList) }

    func statusText(me: String, partner: String) -> String? {
        if watched { return nil }
        if isArchiveOnly { return "Schon gesehen" }
        if isMatched { return "Match" }
        if addedByID == me {
            switch partnerVote?.decisionValue ?? .undecided {
            case .no: return "\(partner) möchte nicht"
            case .seen: return "\(partner) hat ihn schon gesehen"
            default: return "Wartet auf \(partner)"
            }
        }
        switch vote(of: me)?.decisionValue ?? .undecided {
        case .undecided: return "Neuer Vorschlag"
        case .no: return "Du möchtest nicht"
        case .seen: return "Du hast ihn schon gesehen"
        case .yes: return nil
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
