import Foundation

/// Gemeinsamer Speicher von App und Share Extension.
enum AppGroup {
    static let identifier = "group.de.hfuhrmann.Watchlist"
    static let defaults: UserDefaults = UserDefaults(suiteName: identifier) ?? .standard

    /// Einmalige Übernahme von Einstellungen aus den Standard-Defaults.
    static func migrateLegacyDefaults() {
        for key in [MetadataService.tmdbKeyDefaultsKey, MetadataService.omdbKeyDefaultsKey] {
            if defaults.string(forKey: key) == nil, let old = UserDefaults.standard.string(forKey: key) {
                defaults.set(old, forKey: key)
            }
        }
    }
}

enum MediaType: String, CaseIterable, Identifiable, Hashable, Codable {
    case movie, series

    var id: String { rawValue }
    var label: String { self == .movie ? "Film" : "Serie" }
    var pluralLabel: String { self == .movie ? "Filme" : "Serien" }
    var tmdbPath: String { self == .movie ? "movie" : "tv" }

    init?(tmdb: String) {
        switch tmdb {
        case "movie": self = .movie
        case "tv": self = .series
        default: return nil
        }
    }
}

/// Eindeutiger Schlüssel eines TMDB-Titels, z. B. „movie-693134“.
func tmdbKey(_ type: MediaType, _ id: Int) -> String { "\(type.rawValue)-\(id)" }

func splitList(_ s: String?) -> [String] {
    (s ?? "").split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

enum Providers {
    static let all = [
        "Netflix", "Apple TV+", "Disney+", "Prime Video", "WOW", "Joyn",
        "RTL+", "Paramount+", "MagentaTV", "ARD/ZDF Mediathek", "Kino", "Andere",
    ]

    /// Dienste, die sich im Entdecken-Bereich abonnieren lassen.
    static let streaming = Array(all.dropLast(2))
    static let defaultSubscriptions = ["Netflix", "Apple TV+", "Disney+", "Prime Video"]
    static let subscriptionsKey = "subscribedProviders"

    static var subscriptions: [String] {
        get {
            let stored = AppGroup.defaults.string(forKey: subscriptionsKey)
            return stored.map { splitList($0) } ?? defaultSubscriptions
        }
        set { AppGroup.defaults.set(newValue.joined(separator: ","), forKey: subscriptionsKey) }
    }

    static func normalize(_ raw: String) -> String {
        let n = raw.lowercased()
        if n.contains("netflix") { return "Netflix" }
        if n.contains("apple tv") { return "Apple TV+" }
        if n.contains("disney") { return "Disney+" }
        if n.contains("amazon") || n.contains("prime video") { return "Prime Video" }
        if n.hasPrefix("wow") || n.contains("sky") { return "WOW" }
        if n.contains("joyn") { return "Joyn" }
        if n.contains("rtl") { return "RTL+" }
        if n.contains("paramount") { return "Paramount+" }
        if n.contains("magenta") { return "MagentaTV" }
        if n.contains("ard") || n.contains("zdf") { return "ARD/ZDF Mediathek" }
        return raw
    }

    static func normalized(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.map(normalize).filter { seen.insert($0).inserted }
    }
}

enum Formatting {
    static func runtime(minutes: Int, seasons: Int, kind: MediaType) -> String? {
        var parts: [String] = []
        if minutes > 0 {
            if kind == .series {
                parts.append("≈ \(minutes) min/Folge")
            } else if minutes >= 60 {
                parts.append("\(minutes / 60) h \(minutes % 60) min")
            } else {
                parts.append("\(minutes) min")
            }
        }
        if kind == .series, seasons > 0 {
            parts.append(seasons == 1 ? "1 Staffel" : "\(seasons) Staffeln")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func metaLine(year: String?, kind: MediaType, genres: [String]) -> String {
        [year, kind.label, genres.prefix(2).joined(separator: ", ")]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    static func trailerSearchURL(name: String, year: String) -> URL? {
        let q = "\(name) \(year) trailer deutsch"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://www.youtube.com/results?search_query=\(q)")
    }
}

struct SearchResult: Identifiable, Hashable {
    var id: String { tmdbKey(mediaType, tmdbID) }
    let tmdbID: Int
    let mediaType: MediaType
    let name: String
    let year: String
    let posterURL: String
    let overview: String
    var rating: Double = 0
}

/// Bearbeitbare Kopie eines Titels (Formular, Metadaten-Abruf).
struct TitleDraft: Hashable {
    var name = ""
    var mediaType: MediaType = .movie
    var year = ""
    var genres = ""
    var providers: [String] = []
    var runtimeMinutes = 0
    var seasons = 0
    var imdbRating = ""
    var rtRating = ""
    var trailerURL = ""
    var summary = ""
    var posterURL = ""
    var tmdbID = 0
    var imdbID = ""

    init(name: String = "") { self.name = name }

    init(result: SearchResult) {
        name = result.name
        mediaType = result.mediaType
        year = result.year
        posterURL = result.posterURL
        summary = result.overview
        tmdbID = result.tmdbID
    }

    var key: String? { tmdbID > 0 ? tmdbKey(mediaType, tmdbID) : nil }
}
