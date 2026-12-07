import CoreData
import SwiftUI

/// Filme, Serien oder beides.
enum DiscoverKind: String, CaseIterable, Identifiable {
    case all, movie, series
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "Alle"
        case .movie: return "Filme"
        case .series: return "Serien"
        }
    }
    var types: [MediaType] {
        switch self {
        case .all: return [.movie, .series]
        case .movie: return [.movie]
        case .series: return [.series]
        }
    }
}

/// Lädt aktuell verfügbare Titel der abonnierten Dienste (TMDB Discover, Region DE).
@MainActor
final class DiscoverModel: ObservableObject {
    @Published var kind: DiscoverKind = .all
    /// Ausgeblendete Genres (pro Gerät gespeichert).
    @Published var excludedGenres: Set<String> {
        didSet { AppGroup.defaults.set(Array(excludedGenres), forKey: Self.excludedGenresKey) }
    }
    @Published var sort: MetadataService.DiscoverSort = .popular
    @Published private(set) var items: [SearchResult] = []
    @Published private(set) var details: [String: TitleDraft] = [:]
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var dismissed: Set<String>
    @Published private(set) var genreMap: [MediaType: [String: Int]] = [:]

    private var pages: [MediaType: Int] = [:]
    private var totalPages: [MediaType: Int] = [:]
    private var providerMap: [String: [Int]]?
    private var loadedConfig = ""
    private static let dismissedKey = "discoverDismissed"
    private static let excludedGenresKey = "discoverExcludedGenres"

    init() {
        dismissed = Set(AppGroup.defaults.stringArray(forKey: Self.dismissedKey) ?? [])
        excludedGenres = Set(AppGroup.defaults.stringArray(forKey: Self.excludedGenresKey) ?? [])
    }

    private var service: MetadataService { .current }
    private var config: String {
        "\(kind.rawValue)|\(excludedGenres.sorted().joined(separator: ","))|\(sort.rawValue)|\(Providers.subscriptions.joined(separator: ","))"
    }

    /// Genres, die für die gewählte Art (Filme/Serien/beides) existieren.
    var availableGenres: [String] {
        Set(kind.types.flatMap { genreMap[$0]?.keys.map { $0 } ?? [] }).sorted()
    }

    /// Titel, deren Details nicht geladen werden konnten (werden dann mit Basisdaten gezeigt).
    @Published private(set) var failedDetails: Set<String> = []

    /// In dieser Sitzung übersprungene Titel – sie kommen nach allen anderen geladenen Titeln
    /// wieder und stehen nach einem Neustart wieder an ihrem normalen Platz.
    @Published private(set) var skipped: [String] = []

    func visible(excluding existing: Set<String>) -> [SearchResult] {
        let open = items.filter { !existing.contains($0.id) && !dismissed.contains($0.id) && isOnSubscribedService($0.id) }
        let later = Set(skipped)
        return open.filter { !later.contains($0.id) } + skipped.compactMap { id in open.first { $0.id == id } }
    }

    func skip(_ result: SearchResult) {
        skipped.removeAll { $0 == result.id }
        skipped.append(result.id)
    }

    /// TMDB liefert bei der Suche nach Anbietern vereinzelt Titel, die nicht (mehr) auf einem
    /// abonnierten Dienst laufen. Sobald die Details da sind, werden solche Titel aussortiert.
    func isOnSubscribedService(_ id: String) -> Bool {
        guard let providers = details[id]?.providers, !providers.isEmpty else { return true }
        return !Set(Providers.subscriptions).isDisjoint(with: providers)
    }

    func hasDetails(_ id: String) -> Bool {
        details[id] != nil || failedDetails.contains(id)
    }

    func reloadIfNeeded(existing: Set<String> = []) async {
        guard config != loadedConfig else { return }
        await reload(existing: existing)
    }

    func reload(existing: Set<String> = []) async {
        loadedConfig = config
        items = []
        pages = [:]
        totalPages = [:]
        errorMessage = nil
        await loadMore(existing: existing)
    }

    /// Gibt es für die aktuelle Auswahl noch nicht geladene Seiten?
    var hasMorePages: Bool {
        kind.types.contains { (pages[$0] ?? 0) < (totalPages[$0] ?? 1) }
    }

    /// Typen, die für die aktuelle Auswahl abgefragt werden, mit den IDs der ausgeblendeten Genres.
    private var queries: [(MediaType, [Int])] {
        kind.types.map { type in
            (type, excludedGenres.compactMap { genreMap[type]?[$0] }.sorted())
        }
    }

    /// Lädt so lange weitere Seiten, bis genug noch nicht gesehene Titel bereitstehen.
    /// Früher wurde nur eine Seite geladen: Waren darauf alle Titel schon entschieden oder
    /// abgelehnt, blieb die Liste leer und es hieß fälschlich „Alles gesichtet“.
    func loadMore(existing: Set<String> = [], minimum: Int = 8, maxPages: Int = 12) async {
        guard service.hasTMDB, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let requestedConfig = config
        var rounds = 0
        repeat {
            await loadNextPage()
            rounds += 1
        } while requestedConfig == config && errorMessage == nil && hasMorePages
            && visible(excluding: existing).count < minimum && rounds < maxPages
    }

    private func loadNextPage() async {
        do {
            if providerMap == nil { providerMap = try await service.providerIDs() }
            if genreMap.isEmpty {
                for type in MediaType.allCases { genreMap[type] = try await service.genres(type: type) }
            }
            let ids = Providers.subscriptions.flatMap { providerMap?[$0] ?? [] }
            guard !ids.isEmpty else {
                errorMessage = "In den Einstellungen mindestens einen Streaming-Dienst auswählen."
                return
            }
            let requestedConfig = config
            var batches: [[SearchResult]] = []
            for (type, excludedIDs) in queries {
                let next = (pages[type] ?? 0) + 1
                guard next <= (totalPages[type] ?? 1) else { continue }
                let response = try await service.discover(type: type, providerIDs: ids, sort: sort, page: next, excludedGenreIDs: excludedIDs)
                guard requestedConfig == config else { return }
                pages[type] = next
                totalPages[type] = min(response.totalPages, 500)
                batches.append(response.results)
            }
            // Filme und Serien abwechselnd mischen.
            var merged: [SearchResult] = []
            for i in 0..<(batches.map(\.count).max() ?? 0) {
                for batch in batches where i < batch.count { merged.append(batch[i]) }
            }
            let known = Set(items.map(\.id))
            items += merged.filter { !known.contains($0.id) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func draft(for result: SearchResult) async -> TitleDraft {
        if let d = details[result.id] { return d }
        do {
            var d = try await service.details(tmdbID: result.tmdbID, type: result.mediaType)
            if d.summary.isEmpty { d.summary = result.overview }
            details[result.id] = d
            return d
        } catch {
            failedDetails.insert(result.id)
            return TitleDraft(result: result)
        }
    }

    func prefetch(_ results: ArraySlice<SearchResult>) {
        for r in results where details[r.id] == nil {
            Task { _ = await draft(for: r) }
        }
    }

    func dismiss(_ result: SearchResult) {
        dismissed.insert(result.id)
        AppGroup.defaults.set(Array(dismissed), forKey: Self.dismissedKey)
    }

    func forgetDismissed(_ key: String) {
        dismissed.remove(key)
        AppGroup.defaults.set(Array(dismissed), forKey: Self.dismissedKey)
    }

    func resetDismissed() {
        dismissed = []
        AppGroup.defaults.removeObject(forKey: Self.dismissedKey)
    }
}

/// Bereich in Entdecken: Vorschläge der anderen Person oder Titel der Streaming-Dienste.
enum DiscoverSource: Hashable { case proposals, streaming }

struct DiscoverView: View {
    @EnvironmentObject private var identity: Identity
    @StateObject private var model = DiscoverModel()
    @FetchRequest(sortDescriptors: []) private var titles: FetchedResults<WatchTitle>
    @FetchRequest(sortDescriptors: []) private var votes: FetchedResults<Vote>
    @State private var source: DiscoverSource?
    @State private var showGenres = false
    /// Titel, deren Details nach dem Speichern noch nachgeladen werden.
    @State private var completing: Set<String> = []

    private var pendingCount: Int {
        _ = votes.count
        return ProposalsView.pending(titles, me: identity.memberID).count
    }
    private var partner: String { Partner.name(from: titles, me: identity.memberID) }
    /// Ohne Auswahl: Vorschläge, falls welche offen sind, sonst Streaming.
    private var currentSource: DiscoverSource { source ?? (pendingCount > 0 ? .proposals : .streaming) }
    private var sourceBinding: Binding<DiscoverSource> {
        Binding(get: { currentSource }, set: { source = $0 })
    }

    /// Genres für das Menü: bei Vorschlägen aus den Titeln, sonst von TMDB.
    private var genreOptions: [String] {
        if currentSource == .proposals {
            let pending = ProposalsView.pending(titles, me: identity.memberID, kind: model.kind)
            return Array(Set(pending.flatMap(\.genreList))).sorted()
        }
        return model.availableGenres
    }

    @State private var match: MatchEvent?
    @State private var showSettings = false
    @State private var lastAdded: String?

    /// Ausgeblendet wird, wozu ich mich schon entschieden habe oder was jemand sehen will
    /// (steht dann in Vorschläge/Listen). Titel, die nur die andere Person archiviert hat,
    /// bleiben sichtbar.
    private var existingKeys: Set<String> {
        let me = identity.memberID
        return Set(titles.filter { $0.vote(of: me) != nil || !$0.yesVoters.isEmpty }.compactMap(\.tmdbKeyValue))
    }
    private var queue: [SearchResult] { model.visible(excluding: existingKeys) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Bereich", selection: sourceBinding) {
                    Text(pendingCount > 0 ? "Von \(partner) · \(pendingCount)" : "Von \(partner)")
                        .tag(DiscoverSource.proposals)
                    Text("Streaming").tag(DiscoverSource.streaming)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                Picker("Art", selection: $model.kind) {
                    ForEach(DiscoverKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if !model.excludedGenres.isEmpty {
                    HStack {
                        Button {
                            model.excludedGenres = []
                        } label: {
                            Label(model.excludedGenres.count == 1
                                  ? "Ohne \(model.excludedGenres.first!)"
                                  : "\(model.excludedGenres.count) Genres ausgeblendet",
                                  systemImage: "xmark.circle.fill")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(.horizontal)
                }

                if currentSource == .proposals {
                    ProposalsView(kind: model.kind, excludedGenres: model.excludedGenres, match: $match) {
                        source = .streaming
                    }
                } else {
                    content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
            .navigationTitle("Entdecken")
            .toolbar {
                if currentSource == .streaming {
                    ToolbarItem(placement: .topBarLeading) { sortMenu }
                }
                ToolbarItem(placement: .topBarLeading) { genreMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Einstellungen")
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { Task { await model.reloadIfNeeded(existing: existingKeys) } }) {
                SettingsView()
            }
            .task {
                await model.reloadIfNeeded(existing: existingKeys)
                await archiveFormerlyDismissed()
            }
            .onChange(of: model.kind) {
                Task { await model.reload(existing: existingKeys) }
            }
            .onChange(of: model.excludedGenres) { Task { await model.reload(existing: existingKeys) } }
            .sheet(isPresented: $showGenres) {
                GenreFilterSheet(options: genreOptions, excluded: $model.excludedGenres)
            }
            .onChange(of: model.sort) { Task { await model.reload(existing: existingKeys) } }
            .onChange(of: queue.count) { _, count in
                if count < 5 { Task { await model.loadMore(existing: existingKeys) } }
            }
            .matchBanner($match)
        }
    }

    @ViewBuilder private var content: some View {
        if !MetadataService.current.hasTMDB {
            ContentUnavailableView {
                Label("TMDB-Key fehlt", systemImage: "key")
            } description: {
                Text("Entdecken nutzt die Verfügbarkeitsdaten von TMDB/JustWatch. Den kostenlosen Key in den Einstellungen hinterlegen.")
            } actions: {
                Button("Einstellungen") { showSettings = true }
            }
        } else if let current = queue.first, !model.hasDetails(current.id) {
            // Erst anzeigen, wenn klar ist, dass der Titel auf einem eurer Dienste läuft.
            FilmReelLoading(text: "Prüfe Verfügbarkeit …")
                .task(id: current.id) {
                    _ = await model.draft(for: current)
                    model.prefetch(queue.dropFirst().prefix(4))
                }
        } else if let current = queue.first {
            let info = model.details[current.id].map(CardInfo.init(draft:)) ?? CardInfo(draft: TitleDraft(result: current))
            VStack(spacing: 16) {
                InfoCard(info: info)
                .id(current.id)
                .transition(.opacity)
                .overlay(alignment: .topTrailing) {
                    // Details der Karte oder eines eben abgelegten Titels werden noch geladen.
                    if model.details[current.id] == nil || !completing.isEmpty {
                        FilmReelSpinner(size: 16).padding(10)
                    }
                }
                .overlay(alignment: .top) {
                    if let status = lastAdded {
                        Text(status)
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, -14)
                            .transition(.opacity)
                            .task(id: status) {
                                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                                withAnimation { lastAdded = nil }
                            }
                    }
                }
                .task(id: current.id) {
                    _ = await model.draft(for: current)
                    model.prefetch(queue.dropFirst().prefix(4))
                }

                ThumbsBar(onNo: {
                    reject(current)
                }, onYes: {
                    thumbsUp(current)
                }, onSeen: {
                    markSeen(current)
                }, onSkip: {
                    model.skip(current)
                    lastAdded = "„\(info.name)“ übersprungen – kommt später wieder"
                })
            }
            .padding([.horizontal, .bottom])
            .animation(.easeInOut(duration: 0.25), value: current.id)
        } else if model.isLoading {
            FilmReelLoading(text: "Lade Titel eurer Dienste …")
        } else if let error = model.errorMessage {
            ContentUnavailableView {
                Label("Nichts geladen", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Erneut versuchen") { Task { await model.reload(existing: existingKeys) } }
            }
        } else if model.hasMorePages {
            // Viele Titel hintereinander waren schon bekannt – weitersuchen statt „Alles gesichtet“.
            FilmReelLoading(text: "Suche weitere Titel …")
                .task { await model.loadMore(existing: existingKeys) }
        } else {
            ContentUnavailableView {
                Label("Alles gesichtet", systemImage: "checkmark.circle")
            } description: {
                Text("Für diese Auswahl gibt es keine weiteren Titel. Abgelehnte und gesehene Titel stehen im Archiv.")
            } actions: {
                Button("Neu laden") { Task { await model.reload(existing: existingKeys) } }
            }
        }
    }

    private var genreMenu: some View {
        Button { showGenres = true } label: {
            Image(systemName: model.excludedGenres.isEmpty ? "theatermasks" : "theatermasks.fill")
        }
        .accessibilityLabel("Genres ein- und ausblenden")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortierung", selection: $model.sort) {
                ForEach(MetadataService.DiscoverSort.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Label(model.sort.label, systemImage: "arrow.up.arrow.down")
                .labelStyle(.titleAndIcon)
                .font(.subheadline)
        }
    }

    /// Sofort speichern – mit den schon geladenen Infos oder den Basisdaten aus der Liste –,
    /// damit die nächste Karte ohne Wartezeit erscheint. Fehlende Infos werden nachgeladen.
    private func availableDraft(for result: SearchResult) -> TitleDraft {
        model.details[result.id] ?? TitleDraft(result: result)
    }

    private func completeInBackground(_ title: WatchTitle, from result: SearchResult) {
        guard model.details[result.id] == nil else { return }
        completing.insert(result.id)
        Task {
            defer { completing.remove(result.id) }
            let full = await model.draft(for: result)
            // Nur übernehmen, wenn die Details wirklich geladen wurden.
            guard model.details[result.id] != nil, !title.isDeleted else { return }
            PersistenceController.shared.update(title, with: full)
        }
    }

    private func reject(_ result: SearchResult) {
        let title = PersistenceController.shared.archive(availableDraft(for: result), decision: .no, by: identity)
        lastAdded = "„\(title.displayName)“ abgelehnt"
        completeInBackground(title, from: result)
    }

    /// Früher hat „Eher nicht“ in Streaming Titel nur lokal ausgeblendet. Diese werden einmalig
    /// mit Details von TMDB ins Archiv „Abgelehnt“ übernommen.
    private func archiveFormerlyDismissed() async {
        let service = MetadataService.current
        guard service.hasTMDB else { return }
        for key in model.dismissed {
            let parts = key.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, let type = MediaType(rawValue: String(parts[0])), let id = Int(parts[1]),
                  let draft = try? await service.details(tmdbID: id, type: type), !draft.name.isEmpty
            else { continue }
            PersistenceController.shared.archive(draft, decision: .no, by: identity)
            model.forgetDismissed(key)
        }
    }

    private func markSeen(_ result: SearchResult) {
        let title = PersistenceController.shared.markSeen(availableDraft(for: result), by: identity)
        lastAdded = "„\(title.displayName)“ als gesehen abgelegt"
        completeInBackground(title, from: result)
    }

    private func thumbsUp(_ result: SearchResult) {
        let (outcome, title) = PersistenceController.shared.addOrMatch(availableDraft(for: result), by: identity)
        if outcome != .alreadyListed { completeInBackground(title, from: result) }
        switch outcome {
        case .matched:
            lastAdded = nil
            withAnimation(.easeOut) {
                match = MatchEvent(name: title.displayName) {
                    PersistenceController.shared.setDecision(.undecided, on: title, by: identity)
                }
            }
        case .added:
            lastAdded = "„\(title.displayName)“ vorgeschlagen"
        case .alreadyListed:
            lastAdded = nil
        }
    }
}

/// Genres einzeln ein- und ausblenden.
struct GenreFilterSheet: View {
    let options: [String]
    @Binding var excluded: Set<String>
    @Environment(\.dismiss) private var dismiss

    /// Auch aktuell nicht vorkommende, aber ausgeblendete Genres anzeigen, damit sie sich wieder einschalten lassen.
    private var allOptions: [String] { Array(Set(options).union(excluded)).sorted() }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(allOptions, id: \.self) { genre in
                        Toggle(genre, isOn: Binding(
                            get: { !excluded.contains(genre) },
                            set: { on in
                                if on { excluded.remove(genre) } else { excluded.insert(genre) }
                            }
                        ))
                    }
                } footer: {
                    Text("Ausgeschaltete Genres werden in Entdecken nicht angezeigt – bei Vorschlägen und bei Streaming. Die Auswahl gilt für dieses Gerät.")
                }
            }
            .overlay {
                if allOptions.isEmpty {
                    ContentUnavailableView("Keine Genres", systemImage: "theatermasks",
                                           description: Text("Die Genres werden geladen, sobald Streaming einmal geöffnet wurde."))
                }
            }
            .navigationTitle("Genres")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Alle einblenden") { excluded = [] }
                        Button("Alle ausblenden") { excluded = Set(allOptions) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
