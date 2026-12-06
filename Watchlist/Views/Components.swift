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
            .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .foregroundStyle(.primary.opacity(0.8))
    }
}

/// Anzeigedaten einer Karte – aus einem gespeicherten Titel oder einem TMDB-Entwurf.
struct CardInfo {
    var name: String
    var metaLine: String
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
        metaLine = t.metaLine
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
        metaLine = Formatting.metaLine(year: d.year, kind: d.mediaType, genres: splitList(d.genres))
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
        FlowLayout(spacing: 12) {
            if !imdb.isEmpty { Metric(label: "IMDb", value: imdb) }
            if !rt.isEmpty { Metric(label: "RT", value: rt) }
            if let runtime { Text(runtime).foregroundStyle(.secondary) }
        }
        .font(.caption)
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

/// Große Karte für Vorschläge und Entdecken.
struct InfoCard<Footer: View>: View {
    let info: CardInfo
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                PosterView(url: info.posterURL, width: 112)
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
                    FlowLayout {
                        ForEach(info.providers, id: \.self) { ProviderBadge(name: $0) }
                    }
                }
            }

            if !info.summary.isEmpty {
                Text(info.summary)
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(8)
            }

            if let link = info.trailerURL {
                Link(destination: link) {
                    Label(info.hasDirectTrailer ? "Trailer ansehen" : "Trailer suchen", systemImage: "play.circle")
                }
                .font(.callout.weight(.medium))
            }

            Spacer(minLength: 0)
            Divider()
            footer
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                Color(.secondarySystemGroupedBackground)
                // Dezent unterlegtes, stark weichgezeichnetes Poster
                AsyncImage(url: info.posterURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill().blur(radius: 50).opacity(0.18)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        )
    }
}

/// Daumen runter / Daumen hoch unter einer Karte.
struct ThumbsBar: View {
    var disabled = false
    let onNo: () -> Void
    let onYes: () -> Void
    var onSeen: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            buttons
            if let onSeen {
                Button(action: onSeen) {
                    Label("Schon gesehen", systemImage: "eye")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderless)
                .tint(.secondary)
                .disabled(disabled)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button(action: onNo) {
                Label("Eher nicht", systemImage: "hand.thumbsdown")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.secondary)

            Button(action: onYes) {
                Label("Will ich sehen", systemImage: "hand.thumbsup")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .font(.callout.weight(.medium))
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
                PopcornMatchIcon(size: 46)
            } else {
                Image(systemName: "eye.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
                    .frame(width: 46, height: 46)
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
        content.overlay(alignment: .top) {
            if let event = match {
                MatchBanner(name: event.name, kind: event.kind, undo: event.undo.map { undo in
                    { undo(); withAnimation { match = nil } }
                })
                .padding(.horizontal)
                .padding(.top, 4)
                .transition(.opacity)
                .task(id: event.id) {
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                    withAnimation { match = nil }
                }
            }
        }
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

struct StarRating: View {
    let value: Int16
    var onChange: ((Int16) -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= value ? "star.fill" : "star")
                    .foregroundStyle(.yellow)
                    .onTapGesture {
                        guard let onChange else { return }
                        onChange(Int16(i) == value ? 0 : Int16(i))
                    }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(value) von 5 Sternen")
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
                if let status = title.statusText(me: me, partner: partner) {
                    Text(status)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(title.isMatched ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
            }
        }
        .padding(.vertical, 2)
    }
}
