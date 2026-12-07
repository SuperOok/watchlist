import SwiftUI

struct PosterView: View {
    let url: URL?
    var width: CGFloat = 60

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "film").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: width / 10))
    }
}

struct ProviderBadge: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .foregroundStyle(.primary.opacity(0.8))
    }
}

/// Anzeigedaten einer Karte – aus einem gespeicherten Titel oder einem TMDB-Entwurf.
struct CardInfo {
    var name: String
    /// Jahr · Land · Art (ohne Genres – die stehen in einer eigenen Zeile).
    var metaLine: String
    var genres: [String]
    var cast: [String]
    var imdbRating: String
    var rtRating: String
    var runtimeText: String?
    var providers: [String]
    var summary: String
    var posterURL: URL?
    var trailerURL: URL?
    var hasDirectTrailer: Bool

    init(title t: WatchTitle) {
        name = t.displayName
        metaLine = Formatting.metaLine(year: t.year, countries: t.countryList, kind: t.kind, genres: [])
        genres = t.genreList
        cast = t.castList
        imdbRating = t.imdbRating ?? ""
        rtRating = t.rtRating ?? ""
        runtimeText = t.runtimeText
        providers = t.providerList
        summary = t.summary ?? ""
        posterURL = t.posterLink
        trailerURL = t.trailerLink
        hasDirectTrailer = t.hasDirectTrailer
    }

    init(draft d: TitleDraft) {
        name = d.name
        metaLine = Formatting.metaLine(year: d.year, countries: splitList(d.countries), kind: d.mediaType, genres: [])
        genres = splitList(d.genres)
        cast = splitList(d.cast)
        imdbRating = d.imdbRating
        rtRating = d.rtRating
        runtimeText = Formatting.runtime(minutes: d.runtimeMinutes, seasons: d.seasons, kind: d.mediaType)
        providers = d.providers
        summary = d.summary
        posterURL = URL(string: d.posterURL)
        hasDirectTrailer = !d.trailerURL.isEmpty
        trailerURL = hasDirectTrailer ? URL(string: d.trailerURL) : Formatting.trailerSearchURL(name: d.name, year: d.year)
    }
}

/// Bewertungen als ruhige Kennzahlen statt Emojis.
struct RatingsLine: View {
    let imdb: String
    let rt: String
    let runtime: String?

    init(title: WatchTitle) {
        imdb = title.imdbRating ?? ""
        rt = title.rtRating ?? ""
        runtime = title.runtimeText
    }

    init(info: CardInfo) {
        imdb = info.imdbRating
        rt = info.rtRating
        runtime = info.runtimeText
    }

    var body: some View {
        // Alles in einer Zeile; wird es zu breit, fällt erst die Staffelzahl, dann die Laufzeit weg.
        ViewThatFits(in: .horizontal) {
            line(runtime: runtime)
            line(runtime: runtime?.components(separatedBy: " · ").first)
            line(runtime: nil)
        }
        .font(.caption)
    }

    private func line(runtime: String?) -> some View {
        HStack(spacing: 12) {
            if !imdb.isEmpty { Metric(label: "IMDb", value: imdb) }
            if !rt.isEmpty { Metric(label: "RT", value: rt) }
            if let runtime { Text(runtime).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private struct Metric: View {
        let label: String
        let value: String

        var body: some View {
            HStack(spacing: 4) {
                Text(label)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
        }
    }
}

/// Kleines Symbol vor der Darstellerzeile, oben bündig mit dem Text.
private struct CastLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon.font(.caption2).imageScale(.small)
            configuration.title
        }
    }
}

/// Große Karte für Vorschläge und Entdecken.
struct InfoCard: View {
    let info: CardInfo
    /// Durchschnittsfarbe des Posters für eine dezente Tönung der Karte.
    @State private var tint: Color?
    /// Aufgeklappte Zusammenfassung: Kopfbereich schrumpft auf den Titel, der Text bekommt die Karte.
    @State private var summaryExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if summaryExpanded {
                Text(info.name)
                    .font(.title3.weight(.semibold))
                    .fontDesign(.serif)
                    .lineLimit(1)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    PosterView(url: info.posterURL, width: 104)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(info.name)
                            .font(.title2.weight(.semibold))
                            .fontDesign(.serif)
                            .lineLimit(3)
                        if !info.metaLine.isEmpty {
                            Text(info.metaLine)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        RatingsLine(info: info)
                        if !info.genres.isEmpty {
                            Text(info.genres.joined(separator: ", "))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if !info.cast.isEmpty {
                            Label {
                                Text(info.cast.prefix(3).joined(separator: ", "))
                            } icon: {
                                Image(systemName: "person.2.fill")
                            }
                            .labelStyle(CastLabelStyle())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .accessibilityLabel("Mit \(info.cast.prefix(3).joined(separator: ", "))")
                        }
                    }
                }
            }

            if !info.summary.isEmpty {
                // Vorrang beim Platz: so viel Zusammenfassung wie in die Karte passt.
                SummaryText(text: info.summary, expanded: $summaryExpanded)
                    .layoutPriority(1)
            }

            if !summaryExpanded { Spacer(minLength: 0) }
            Divider()
            HStack(spacing: 8) {
                if let link = info.trailerURL {
                    Link(destination: link) {
                        Label(info.hasDirectTrailer ? "Trailer ansehen" : "Trailer suchen", systemImage: "play.circle")
                    }
                    .font(.subheadline.weight(.medium))
                    .layoutPriority(1)
                }
                Spacer(minLength: 4)
                ProviderBadges(providers: info.providers)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // Theme-Fläche, oben leicht in der Farbe des Posters getönt.
            Theme.card
                .overlay {
                    LinearGradient(colors: [(tint ?? .clear).opacity(0.28), (tint ?? .clear).opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .animation(.easeOut(duration: 0.4), value: tint)
        }
        .task(id: info.posterURL) { tint = await PosterPalette.color(for: info.posterURL) }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        )
    }
}

/// Zusammenfassung in der Vorschaukarte: gekürzt mit „mehr“, per Tippen aufgeklappt und dann scrollbar.
private struct SummaryText: View {
    let text: String
    @Binding var expanded: Bool

    var body: some View {
        Group {
            if expanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        summaryText
                        toggleHint("weniger", systemImage: "chevron.up")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.visible)
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // Passt der ganze Text, erscheint er ohne Hinweis; sonst gekürzt mit „mehr“.
                ViewThatFits(in: .vertical) {
                    summaryText.fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        summaryText.lineLimit(10)
                        toggleHint("mehr", systemImage: "chevron.down")
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityHint(expanded ? "Tippen zum Einklappen" : "Tippen zeigt die ganze Zusammenfassung")
    }

    private var summaryText: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.primary.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggleHint(_ label: String, systemImage: String) -> some View {
        Label(label, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tint)
    }
}

/// Dienste rechts in der Fußzeile; passt nicht alles, werden die übrigen als „+n“ zusammengefasst.
struct ProviderBadges: View {
    let providers: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach((0...max(0, providers.count - 1)).reversed(), id: \.self) { shownCount in
                badges(showing: shownCount + 1)
            }
        }
    }

    private func badges(showing count: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(providers.prefix(count), id: \.self) { ProviderBadge(name: $0) }
            if providers.count > count {
                ProviderBadge(name: "+\(providers.count - count)")
            }
        }
        .fixedSize()
    }
}

/// Daumen runter / Daumen hoch unter einer Karte.
struct ThumbsBar: View {
    var disabled = false
    let onNo: () -> Void
    let onYes: () -> Void
    var onSeen: (() -> Void)?
    /// Ohne Entscheidung weiter – der Titel kommt später noch einmal.
    var onSkip: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Button(action: onNo) {
                    Label("Eher nicht", systemImage: "hand.thumbsdown")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.secondary)

                Button(action: onYes) {
                    Label("Will ich sehen", systemImage: "hand.thumbsup")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.red)
            }
            .font(.callout.weight(.semibold))

            if onSeen != nil || onSkip != nil {
                HStack(spacing: 14) {
                    if let onSeen {
                        Button(action: onSeen) {
                            Label("Schon gesehen", systemImage: "eye")
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                    }
                    if let onSkip {
                        Button(action: onSkip) {
                            Label("Überspringen", systemImage: "forward")
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                    }
                }
                .font(.subheadline.weight(.medium))
                .buttonStyle(.bordered)
                .tint(.secondary)
            }
        }
        .controlSize(.large)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .disabled(disabled)
    }
}

/// Hinweis nach einem beidseitigen Daumen hoch, mit Popcorn-Animation und Rückgängig.
struct MatchBanner: View {
    let name: String
    var kind: MatchEvent.Kind = .match
    var undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if kind == .match {
                PopcornMatchIcon(size: 72)
            } else {
                Image(systemName: "eye.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                    .frame(width: 52, height: 52)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(kind == .match ? "Match" : "Schon gesehen").font(.subheadline.weight(.semibold))
                Text(kind == .match
                     ? "„\(name)“ steht jetzt auf eurer gemeinsamen Liste."
                     : "„\(name)“ liegt jetzt in deinem Archiv unter „Gesehen“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if let undo {
                Button("Rückgängig", action: undo)
                    .font(.caption.weight(.medium))
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }
}

/// Banner-Steuerung: zeigt den Hinweis 4 Sekunden lang.
struct MatchBannerOverlay: ViewModifier {
    @Binding var match: MatchEvent?

    func body(content: Content) -> some View {
        content
            // Match: groß und mittig über abgedunkelter Oberfläche.
            .overlay {
                if let event = match, event.kind == .match {
                    ZStack {
                        Color.black.opacity(0.35)
                            .ignoresSafeArea()
                            .onTapGesture { withAnimation { match = nil } }
                        MatchCelebration(name: event.name, undo: undoAction(for: event))
                            .padding(.horizontal, 32)
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                    .transition(.opacity)
                    .task(id: event.id) { await dismiss(after: 8, event) }
                }
            }
            // „Schon gesehen“: dezente Leiste oben.
            .overlay(alignment: .top) {
                if let event = match, event.kind == .seen {
                    MatchBanner(name: event.name, kind: event.kind, undo: undoAction(for: event))
                        .padding(.horizontal)
                        .padding(.top, 4)
                        .transition(.opacity)
                        .task(id: event.id) { await dismiss(after: 4, event) }
                }
            }
    }

    private func undoAction(for event: MatchEvent) -> (() -> Void)? {
        event.undo.map { undo in { undo(); withAnimation { match = nil } } }
    }

    private func dismiss(after seconds: Double, _ event: MatchEvent) async {
        do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
        if match?.id == event.id { withAnimation { match = nil } }
    }
}

/// Match-Anzeige: Popcorn-Animation groß in der Mitte, darunter zentrierter Text,
/// auf dem dunkelblauen Verlauf des App-Icons.
struct MatchCelebration: View {
    let name: String
    var undo: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            PopcornMatchIcon(size: 170)
                .padding(.bottom, 4)
            Text("Match")
                .font(.largeTitle.weight(.bold))
                .fontDesign(.serif)
                .foregroundStyle(Theme.cream)
            Text("„\(name)“ steht jetzt auf eurer gemeinsamen Liste.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.85))
            if let undo {
                Button("Rückgängig", action: undo)
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .padding(.top, 6)
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
        .frame(maxWidth: 340)
        .background(Theme.nightGradient, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.15), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .environment(\.colorScheme, .dark)
    }
}

struct MatchEvent: Identifiable {
    enum Kind { case match, seen }
    let id = UUID()
    let name: String
    var kind: Kind = .match
    var undo: (() -> Void)?
}

extension View {
    func matchBanner(_ match: Binding<MatchEvent?>) -> some View {
        modifier(MatchBannerOverlay(match: match))
    }
}

/// Bewertung mit fünf Popcorn-Symbolen (passend zum Match-Motiv).
struct StarRating: View {
    let value: Int16
    var onChange: ((Int16) -> Void)?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                if let onChange {
                    // Eigene Buttons, damit Tippen in Listenzeilen nicht die Detailansicht öffnet.
                    Button {
                        onChange(Int16(i) == value ? 0 : Int16(i))
                    } label: {
                        kernel(filled: i <= value)
                    }
                    .buttonStyle(.borderless)
                } else {
                    kernel(filled: i <= value)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(value) von 5 Popcorn")
        .accessibilityAdjustableAction { direction in
            guard let onChange else { return }
            switch direction {
            case .increment: onChange(min(5, value + 1))
            case .decrement: onChange(max(0, value - 1))
            @unknown default: break
            }
        }
    }

    private func kernel(filled: Bool) -> some View {
        Image(systemName: filled ? "popcorn.fill" : "popcorn")
            .foregroundStyle(filled ? AnyShapeStyle(Theme.red) : AnyShapeStyle(.tertiary))
    }
}

/// „Wie sehr will ich das sehen?“ – 1 bis 5 Flammen.
struct InterestRating: View {
    let value: Int16
    var onChange: ((Int16) -> Void)?

    static func label(_ value: Int16) -> String {
        switch value {
        case 1: return "Wenn's sein muss"
        case 2: return "Ganz nett"
        case 3: return "Gerne"
        case 4: return "Sehr gerne"
        case 5: return "Unbedingt"
        default: return "Noch offen"
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                if let onChange {
                    Button {
                        onChange(Int16(i) == value ? 0 : Int16(i))
                    } label: { flame(filled: i <= value) }
                    .buttonStyle(.borderless)
                } else {
                    flame(filled: i <= value)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Vorfreude: \(Self.label(value))")
        .accessibilityAdjustableAction { direction in
            guard let onChange else { return }
            switch direction {
            case .increment: onChange(min(5, value + 1))
            case .decrement: onChange(max(0, value - 1))
            @unknown default: break
            }
        }
    }

    private func flame(filled: Bool) -> some View {
        Image(systemName: filled ? "flame.fill" : "flame")
            .foregroundStyle(filled ? AnyShapeStyle(Theme.amber) : AnyShapeStyle(.tertiary))
    }
}

/// Gemeinsamer Must-See-Score als kleine Plakette.
struct MustSeeBadge: View {
    let score: Int?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "flame.fill").font(.caption2)
            Text(score.map { "\($0)" } ?? "–").font(.caption.weight(.bold)).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(score == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white))
        .background(score == nil ? AnyShapeStyle(Theme.chip) : AnyShapeStyle(Theme.amber),
                    in: Capsule())
        .accessibilityLabel(score.map { "Must-See-Score \($0) von 100" } ?? "Must-See-Score noch offen")
    }
}

/// Sterne einer bestimmten Stimme; beobachtet die Stimme, damit Änderungen sofort sichtbar sind.
struct VoteStars: View {
    @ObservedObject var vote: Vote
    var onChange: ((Int16) -> Void)?

    var body: some View {
        StarRating(value: vote.stars, onChange: onChange)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            width = max(width, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct TitleRow: View {
    @ObservedObject var title: WatchTitle
    let me: String
    let partner: String
    /// Gemeinsame Liste: eigene Vorfreude (antippbar), Vorfreude der anderen Person und Must-See-Score.
    var interest: InterestInfo?

    struct InterestInfo {
        var mine: Int16
        var partner: Int16
        var score: Int?
        var onChange: (Int16) -> Void
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(url: title.posterLink, width: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.displayName).font(.headline).fontDesign(.serif).lineLimit(2)
                if !title.metaLine.isEmpty {
                    Text(title.metaLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                RatingsLine(title: title)
                FlowLayout {
                    ForEach(title.providerList, id: \.self) { ProviderBadge(name: $0) }
                }
                if let interest {
                    HStack(spacing: 8) {
                        Text("Vorfreude").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        InterestRating(value: interest.mine, onChange: interest.onChange).font(.subheadline)
                    }
                    .padding(.top, 2)
                    Text(interest.partner > 0
                         ? "\(partner): \(InterestRating.label(interest.partner))"
                         : "\(partner) hat noch nicht angegeben")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let status = title.statusText(me: me, partner: partner) {
                    Text(status)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(title.isMatched ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
            }
            if let interest {
                Spacer(minLength: 0)
                MustSeeBadge(score: interest.score)
            }
        }
        .padding(.vertical, 2)
    }
}
