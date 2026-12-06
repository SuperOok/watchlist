import Foundation

/// Ein über die Share Extension gemerkter Titel, den die App beim nächsten Start übernimmt.
struct PendingImport: Codable, Hashable {
    var tmdbID: Int
    var mediaType: MediaType
    var name: String
    var provider: String?
    var createdAt = Date()
}

/// Warteschlange im App-Group-Speicher (Extension schreibt, App liest und leert).
enum ShareInbox {
    private static let key = "pendingImports"

    static func load() -> [PendingImport] {
        guard let data = AppGroup.defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([PendingImport].self, from: data)) ?? []
    }

    static func append(_ item: PendingImport) {
        var items = load()
        items.append(item)
        save(items)
    }

    static func remove(_ done: [PendingImport]) {
        save(load().filter { !done.contains($0) })
    }

    private static func save(_ items: [PendingImport]) {
        AppGroup.defaults.set(try? JSONEncoder().encode(items), forKey: key)
    }
}

/// Liest aus geteilten Links und Texten der Streaming-Apps einen Suchbegriff und den Dienst.
enum ShareParser {
    struct Result: Equatable {
        var query: String
        var provider: String?
    }

    static func parse(text: String?, url: URL?) -> Result {
        // Unsichtbare Formatzeichen (z. B. U+200E aus Safari-Seitentiteln) entfernen.
        let text = String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter {
            $0.properties.generalCategory != .format
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        let link = url ?? firstURL(in: text)
        let provider = link.flatMap { provider(for: $0) } ?? providerMentioned(in: text)

        // 1. Titel in Anführungszeichen („Dark“, "Dark", »Dark«)
        if let quoted = quoted(in: text) { return Result(query: quoted, provider: provider) }

        // 2. Text ohne URL, ohne Website-Zusätze („Severance - Apple TV ansehen“) und Floskeln
        var cleaned = text
        if let link { cleaned = cleaned.replacingOccurrences(of: link.absoluteString, with: " ") }
        cleaned = stripSiteSuffixes(cleaned)
        for phrase in boilerplate {
            cleaned = cleaned.replacingOccurrences(of: phrase, with: " ", options: [.caseInsensitive])
        }
        for name in Providers.streaming {
            cleaned = cleaned.replacingOccurrences(of: name, with: " ", options: .caseInsensitive)
        }
        cleaned = cleaned
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " :-–!.,|·"))
        if cleaned.count >= 2, cleaned.count <= 80 { return Result(query: cleaned, provider: provider) }

        // 3. Sprechender Teil der URL (z. B. tv.apple.com/de/show/severance/umc…)
        if let link, let slug = slug(from: link) { return Result(query: slug, provider: provider) }

        return Result(query: "", provider: provider)
    }

    private static let boilerplate = [
        "Schau dir", "auf Netflix an", "an!", " an.", "Sieh dir", "Check out", "Watch", "on Netflix",
        "jetzt ansehen", "Jetzt streamen", "ansehen auf", "streamen auf", "Ich schaue gerade", "I'm watching",
        "Schau mal", "auf Prime Video", "auf Disney+", "in der Apple TV App", "in der Apple TV-App", "auf Apple TV",
        " ansehen", " streamen",
    ]

    private static let siteWords = ["netflix", "apple tv", "disney", "prime video", "amazon", "wow", "sky",
                                    "joyn", "rtl", "paramount", "magenta", "mediathek", "ansehen", "watch",
                                    "stream", "jetzt", "official site"]

    /// Entfernt durch „ - “, „ – “, „ | “ oder „ · “ abgetrennte Teile, die nur Dienst oder Aufforderung nennen.
    private static func stripSiteSuffixes(_ text: String) -> String {
        for sep in [" | ", " - ", " – ", " — ", " · "] where text.contains(sep) {
            let parts = text.components(separatedBy: sep)
            let kept = parts.filter { part in
                let lower = part.lowercased()
                return !siteWords.contains { lower.contains($0) }
            }
            if kept.isEmpty, let first = parts.first {
                return first
            }
            if kept.count < parts.count {
                return stripSiteSuffixes(kept.joined(separator: sep))
            }
        }
        return text
    }

    private static func firstURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, range: range)?.url
    }

    private static func quoted(in text: String) -> String? {
        let pairs: [(String, String)] = [("„", "“"), ("“", "”"), ("\"", "\""), ("»", "«"), ("«", "»"), ("‘", "’")]
        for (open, close) in pairs {
            guard let start = text.range(of: open),
                  let end = text.range(of: close, range: start.upperBound..<text.endIndex)
            else { continue }
            let inner = text[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces)
            if inner.count >= 2, inner.count <= 80 { return inner }
        }
        return nil
    }

    static func provider(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        if host.contains("netflix") { return "Netflix" }
        if host.contains("tv.apple") { return "Apple TV+" }
        if host.contains("disneyplus") || host.contains("disney") { return "Disney+" }
        if host.contains("primevideo") || (host.contains("amazon") && url.path.contains("video")) || host.contains("app.primevideo") { return "Prime Video" }
        if host.contains("wowtv") || host.contains("wow.tv") || host.contains("sky") { return "WOW" }
        if host.contains("joyn") { return "Joyn" }
        if host.contains("rtl") { return "RTL+" }
        if host.contains("paramount") { return "Paramount+" }
        if host.contains("magenta") { return "MagentaTV" }
        if host.contains("ardmediathek") || host.contains("zdf") { return "ARD/ZDF Mediathek" }
        return nil
    }

    private static func providerMentioned(in text: String) -> String? {
        Providers.streaming.first { text.localizedCaseInsensitiveContains($0) }
    }

    /// Nimmt das längste lesbare Pfadsegment und macht aus „the-bear“ „the bear“.
    private static func slug(from url: URL) -> String? {
        let ignored: Set<String> = ["de", "de-de", "en", "title", "show", "movie", "series", "browse", "detail",
                                    "gp", "video", "watch", "entity", "season", "episode", "film", "serie", "serien"]
        let candidates = url.pathComponents
            .map { $0.lowercased() }
            .filter { !ignored.contains($0) && $0 != "/" }
            .filter { $0.count >= 3 && $0.rangeOfCharacter(from: .letters) != nil }
            .filter { !$0.hasPrefix("umc.") && !$0.hasPrefix("entity-") && !$0.contains(".") }
            // IDs wie „80100172“ oder „0qn3vwlv“ enthalten Ziffern; lesbare Slugs nicht.
            .filter { $0.rangeOfCharacter(from: .decimalDigits) == nil }
        guard let best = candidates.max(by: { ($0.contains("-") ? 1 : 0, $0.count) < ($1.contains("-") ? 1 : 0, $1.count) })
        else { return nil }
        return best.replacingOccurrences(of: "-", with: " ").capitalized
    }
}
