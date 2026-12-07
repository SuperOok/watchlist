import Foundation

/// TMDB liefert Suche, Genres, Laufzeit, Streaming-Anbieter (DE) und Trailer;
/// OMDb ergänzt IMDb- und Rotten-Tomatoes-Bewertung.
struct MetadataService {
    static let tmdbKeyDefaultsKey = "tmdbKey"
    static let omdbKeyDefaultsKey = "omdbKey"

    var tmdbKey: String
    var omdbKey: String

    static var current: MetadataService {
        MetadataService(
            tmdbKey: key(defaultsKey: tmdbKeyDefaultsKey, infoKey: "TMDBAPIKey"),
            omdbKey: key(defaultsKey: omdbKeyDefaultsKey, infoKey: "OMDBAPIKey")
        )
    }

    /// In der App eingegebener Key hat Vorrang; sonst der beim Build eingebaute (Secrets.xcconfig).
    private static func key(defaultsKey: String, infoKey: String) -> String {
        let entered = (AppGroup.defaults.string(forKey: defaultsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !entered.isEmpty { return entered }
        let built = (Bundle.main.object(forInfoDictionaryKey: infoKey) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return built.hasPrefix("$(") ? "" : built
    }

    var hasTMDB: Bool { !tmdbKey.isEmpty }
    var hasOMDb: Bool { !omdbKey.isEmpty }

    enum Failure: LocalizedError {
        case http(Int)
        case invalidResponse
        case notFound

        var errorDescription: String? {
            switch self {
            case .http(401): return "API-Key ungültig."
            case .http(let code): return "Serverfehler (\(code))."
            case .invalidResponse: return "Unerwartete Antwort vom Server."
            case .notFound: return "Kein passender Titel gefunden."
            }
        }
    }

    // MARK: - TMDB

    func search(_ text: String) async throws -> [SearchResult] {
        let json = try await tmdb("/search/multi", [
            URLQueryItem(name: "query", value: text),
            URLQueryItem(name: "include_adult", value: "false"),
        ])
        return Self.parseResults(json, fixedType: nil)
    }

    func details(tmdbID: Int, type: MediaType) async throws -> TitleDraft {
        let path = type == .movie ? "/movie/\(tmdbID)" : "/tv/\(tmdbID)"
        let j = try await tmdb(path, [
            URLQueryItem(name: "append_to_response",
                         value: "videos,external_ids,watch/providers,\(Self.creditsKey(type))"),
            URLQueryItem(name: "include_video_language", value: "de,en"),
        ])

        var d = TitleDraft()
        d.tmdbID = tmdbID
        d.mediaType = type
        d.name = (j["title"] ?? j["name"]) as? String ?? ""
        d.year = String(((j["release_date"] ?? j["first_air_date"]) as? String ?? "").prefix(4))
        d.summary = j["overview"] as? String ?? ""
        d.posterURL = Self.poster(j["poster_path"])
        d.genres = (j["genres"] as? [[String: Any]] ?? [])
            .compactMap { $0["name"] as? String }
            .joined(separator: ", ")
        d.countries = Self.countries(from: j).joined(separator: ", ")
        d.cast = Self.cast(from: j, type: type).joined(separator: ", ")

        if type == .movie {
            d.runtimeMinutes = j["runtime"] as? Int ?? 0
        } else {
            d.runtimeMinutes = (j["episode_run_time"] as? [Int])?.first ?? 0
            d.seasons = j["number_of_seasons"] as? Int ?? 0
        }

        d.imdbID = (j["imdb_id"] as? String)
            ?? ((j["external_ids"] as? [String: Any])?["imdb_id"] as? String)
            ?? ""

        let regions = (j["watch/providers"] as? [String: Any])?["results"] as? [String: Any]
        let de = regions?["DE"] as? [String: Any]
        let offers = ["flatrate", "free", "ads"].flatMap { de?[$0] as? [[String: Any]] ?? [] }
        d.providers = Providers.normalized(offers.compactMap { $0["provider_name"] as? String })

        let videos = (j["videos"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let youtube = videos.filter { ($0["site"] as? String) == "YouTube" }
        if let video = youtube.first(where: { ($0["type"] as? String) == "Trailer" }) ?? youtube.first,
           let key = video["key"] as? String {
            d.trailerURL = "https://www.youtube.com/watch?v=\(key)"
        }

        if hasOMDb { try? await enrichWithOMDb(&d) }
        return d
    }

    // MARK: - Entdecken

    enum DiscoverSort: String, CaseIterable, Identifiable {
        case popular, newest, topRated
        var id: String { rawValue }
        var label: String {
            switch self {
            case .popular: return "Beliebt"
            case .newest: return "Neu erschienen"
            case .topRated: return "Bestbewertet"
            }
        }
    }

    /// TMDB-Anbieter-IDs in Deutschland je normalisiertem Dienstnamen
    /// (mehrere IDs pro Dienst möglich, z. B. Netflix mit Werbung).
    func providerIDs() async throws -> [String: [Int]] {
        var map: [String: Set<Int>] = [:]
        for type in MediaType.allCases {
            let json = try await tmdb("/watch/providers/\(type.tmdbPath)", [
                URLQueryItem(name: "watch_region", value: "DE"),
            ])
            for p in json["results"] as? [[String: Any]] ?? [] {
                guard let id = p["provider_id"] as? Int, let name = p["provider_name"] as? String else { continue }
                map[Providers.normalize(name), default: []].insert(id)
            }
        }
        return map.mapValues { Array($0).sorted() }
    }

    /// Aktuell im Abo (oder kostenlos) verfügbare Titel der gewählten Anbieter.
    /// Genres auf Deutsch, Name → TMDB-ID.
    func genres(type: MediaType) async throws -> [String: Int] {
        let json = try await tmdb("/genre/\(type.tmdbPath)/list", [])
        var map: [String: Int] = [:]
        for g in json["genres"] as? [[String: Any]] ?? [] {
            if let id = g["id"] as? Int, let name = g["name"] as? String { map[name] = id }
        }
        return map
    }

    func discover(type: MediaType, providerIDs: [Int], sort: DiscoverSort, page: Int, excludedGenreIDs: [Int] = []) async throws -> (results: [SearchResult], totalPages: Int) {
        let today = ISO8601DateFormatter.string(from: .now, timeZone: .current, formatOptions: [.withFullDate])
        let dateField = type == .movie ? "primary_release_date" : "first_air_date"
        var items = [
            URLQueryItem(name: "watch_region", value: "DE"),
            URLQueryItem(name: "with_watch_providers", value: providerIDs.map(String.init).joined(separator: "|")),
            URLQueryItem(name: "with_watch_monetization_types", value: "flatrate|free|ads"),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: String(page)),
        ]
        if !excludedGenreIDs.isEmpty {
            // Komma = alle aufgeführten Genres ausschließen.
            items.append(URLQueryItem(name: "without_genres", value: excludedGenreIDs.map(String.init).joined(separator: ",")))
        }
        switch sort {
        case .popular:
            items.append(URLQueryItem(name: "sort_by", value: "popularity.desc"))
        case .newest:
            items.append(URLQueryItem(name: "sort_by", value: "\(dateField).desc"))
            items.append(URLQueryItem(name: "\(dateField).lte", value: today))
            items.append(URLQueryItem(name: "vote_count.gte", value: "10"))
        case .topRated:
            items.append(URLQueryItem(name: "sort_by", value: "vote_average.desc"))
            items.append(URLQueryItem(name: "vote_count.gte", value: type == .movie ? "300" : "150"))
        }
        let json = try await tmdb("/discover/\(type.tmdbPath)", items)
        return (Self.parseResults(json, fixedType: type), json["total_pages"] as? Int ?? 1)
    }

    /// Produktionsländer aus einer TMDB-Detailantwort; bei Serien ersatzweise das Herkunftsland.
    static func countries(from j: [String: Any]) -> [String] {
        var codes = (j["production_countries"] as? [[String: Any]] ?? []).compactMap { $0["iso_3166_1"] as? String }
        if codes.isEmpty { codes = j["origin_country"] as? [String] ?? [] }
        var seen = Set<String>()
        return codes.filter { seen.insert($0).inserted }.map(Formatting.countryName(code:))
    }

    /// Breites Szenenbild für die Detailansicht (nil, wenn TMDB keins hat).
    func backdropURL(tmdbID: Int, type: MediaType) async throws -> URL? {
        let j = try await tmdb("/\(type.tmdbPath)/\(tmdbID)", [])
        guard let path = j["backdrop_path"] as? String, !path.isEmpty else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/w1280\(path)")
    }

    /// Serien: Besetzung über alle Staffeln, nicht nur die der letzten.
    private static func creditsKey(_ type: MediaType) -> String {
        type == .movie ? "credits" : "aggregate_credits"
    }

    /// Hauptbesetzung (nach TMDB-Reihenfolge) aus einer Detailantwort mit Credits.
    static func cast(from j: [String: Any], type: MediaType, limit: Int = 4) -> [String] {
        let people = (j[creditsKey(type)] as? [String: Any])?["cast"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        return people
            .sorted { ($0["order"] as? Int ?? .max) < ($1["order"] as? Int ?? .max) }
            .compactMap { $0["name"] as? String }
            .filter { seen.insert($0).inserted }
            .prefix(limit)
            .map { $0 }
    }

    /// Länder und Hauptbesetzung (ohne OMDb), zum Nachtragen bei gespeicherten Titeln.
    func countriesAndCast(tmdbID: Int, type: MediaType) async throws -> (countries: [String], cast: [String]) {
        let j = try await tmdb("/\(type.tmdbPath)/\(tmdbID)", [
            URLQueryItem(name: "append_to_response", value: Self.creditsKey(type)),
        ])
        return (Self.countries(from: j), Self.cast(from: j, type: type))
    }

    private static func parseResults(_ json: [String: Any], fixedType: MediaType?) -> [SearchResult] {
        let results = json["results"] as? [[String: Any]] ?? []
        return results.compactMap { r in
            guard let type = fixedType ?? (r["media_type"] as? String).flatMap(MediaType.init(tmdb:)),
                  let id = r["id"] as? Int
            else { return nil }
            let date = (r["release_date"] ?? r["first_air_date"]) as? String ?? ""
            return SearchResult(
                tmdbID: id,
                mediaType: type,
                name: (r["title"] ?? r["name"]) as? String ?? "",
                year: String(date.prefix(4)),
                posterURL: Self.poster(r["poster_path"]),
                overview: r["overview"] as? String ?? "",
                rating: r["vote_average"] as? Double ?? 0
            )
        }
    }

    private func tmdb(_ path: String, _ query: [URLQueryItem]) async throws -> [String: Any] {
        var components = URLComponents(string: "https://api.themoviedb.org/3" + path)!
        var items = query + [URLQueryItem(name: "language", value: "de-DE")]
        // Lange Schlüssel sind v4-„Read Access Tokens“, kurze klassische v3-API-Keys.
        let useBearer = tmdbKey.count > 40
        if !useBearer { items.append(URLQueryItem(name: "api_key", value: tmdbKey)) }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        if useBearer { request.setValue("Bearer \(tmdbKey)", forHTTPHeaderField: "Authorization") }
        return try await fetchJSON(request)
    }

    private static func poster(_ path: Any?) -> String {
        guard let p = path as? String, !p.isEmpty else { return "" }
        return "https://image.tmdb.org/t/p/w500\(p)"
    }

    // MARK: - OMDb

    /// Füllt Bewertungen und leere Felder; sucht per IMDb-ID oder, falls keine bekannt, per Titel.
    func enrichWithOMDb(_ d: inout TitleDraft) async throws {
        var items = [URLQueryItem(name: "apikey", value: omdbKey)]
        if !d.imdbID.isEmpty {
            items.append(URLQueryItem(name: "i", value: d.imdbID))
        } else {
            items.append(URLQueryItem(name: "t", value: d.name))
            if !d.year.isEmpty { items.append(URLQueryItem(name: "y", value: d.year)) }
            items.append(URLQueryItem(name: "type", value: d.mediaType == .movie ? "movie" : "series"))
        }
        var components = URLComponents(string: "https://www.omdbapi.com/")!
        components.queryItems = items
        let j = try await fetchJSON(URLRequest(url: components.url!))
        guard (j["Response"] as? String) == "True" else { throw Failure.notFound }

        func value(_ key: String) -> String? {
            guard let s = j[key] as? String, s != "N/A", !s.isEmpty else { return nil }
            return s
        }

        if let r = value("imdbRating") { d.imdbRating = r }
        if let ratings = j["Ratings"] as? [[String: String]],
           let rt = ratings.first(where: { $0["Source"] == "Rotten Tomatoes" })?["Value"] {
            d.rtRating = rt
        }
        if d.imdbID.isEmpty, let id = value("imdbID") { d.imdbID = id }
        if d.name.isEmpty, let t = value("Title") { d.name = t }
        if d.year.isEmpty, let y = value("Year") { d.year = String(y.prefix(4)) }
        if d.genres.isEmpty, let g = value("Genre") { d.genres = g }
        if d.countries.isEmpty, let c = value("Country") { d.countries = c }
        if d.cast.isEmpty, let a = value("Actors") { d.cast = a }
        if d.summary.isEmpty, let p = value("Plot") { d.summary = p }
        if d.posterURL.isEmpty, let p = value("Poster") { d.posterURL = p }
        if d.runtimeMinutes == 0, let r = value("Runtime"),
           let minutes = Int(r.components(separatedBy: " ").first ?? "") {
            d.runtimeMinutes = minutes
        }
        if d.seasons == 0, let s = value("totalSeasons"), let n = Int(s) { d.seasons = n }
    }

    // MARK: - HTTP

    private func fetchJSON(_ request: URLRequest) async throws -> [String: Any] {
        var request = request
        request.timeoutInterval = 15 // statt 60 s Standard: langsames Netz soll nicht blockieren
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.http(http.statusCode)
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.invalidResponse
        }
        return obj
    }
}
