import CoreData
import SwiftUI

/// Lädt aktuell verfügbare Titel der abonnierten Dienste (TMDB Discover, Region DE).
@MainActor
final class DiscoverModel: ObservableObject {
    @Published var type: MediaType = .movie
    @Published var sort: MetadataService.DiscoverSort = .popular
    @Published private(set) var items: [SearchResult] = []
    @Published private(set) var details: [String: TitleDraft] = [:]
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var dismissed: Set<String>

    private var page = 0
    private var totalPages = 1
    private var providerMap: [String: [Int]]?
    private var loadedConfig = ""
    private static let dismissedKey = "discoverDismissed"

    init() {
        dismissed = Set(AppGroup.defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    private var service: MetadataService { .current }
    private var config: String { "\(type.rawValue)|\(sort.rawValue)|\(Providers.subscriptions.joined(separator: ","))" }

    func visible(excluding existing: Set<String>) -> [SearchResult] {
        items.filter { !existing.contains($0.id) && !dismissed.contains($0.id) }
    }

    func reloadIfNeeded() async {
        guard config != loadedConfig else { return }
        await reload()
    }

    func reload() async {
        loadedConfig = config
        items = []
        page = 0
        totalPages = 1
        errorMessage = nil
        await loadMore()
    }

    func loadMore() async {
        guard service.hasTMDB, !isLoading, page < totalPages else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            if providerMap == nil { providerMap = try await service.providerIDs() }
            let ids = Providers.subscriptions.flatMap { providerMap?[$0] ?? [] }
            guard !ids.isEmpty else {
                errorMessage = "In den Einstellungen mindestens einen Streaming-Dienst auswählen."
                return
            }
            let requestedConfig = config
            let response = try await service.discover(type: type, providerIDs: ids, sort: sort, page: page + 1)
            guard requestedConfig == config else { return }
            page += 1
            totalPages = min(response.totalPages, 500)
            let known = Set(items.map(\.id))
            items += response.results.filter { !known.contains($0.id) }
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

    func resetDismissed() {
        dismissed = []
        AppGroup.defaults.removeObject(forKey: Self.dismissedKey)
    }
}

struct DiscoverView: View {
    @EnvironmentObject private var identity: Identity
    @StateObject private var model = DiscoverModel()
    @FetchRequest(sortDescriptors: []) private var titles: FetchedResults<WatchTitle>

    @State private var match: MatchEvent?
    @State private var busy = false
    @State private var showSettings = false
    @State private var lastAdded: String?

    /// Ausgeblendet wird alles, was schon in euren Listen steht – außer Titeln, die nur die
    /// andere Person als „schon gesehen“ abgelegt hat (die kann man selbst noch vorschlagen).
    private var existingKeys: Set<String> {
        let me = identity.memberID
        return Set(titles.filter { !($0.isArchiveOnly && $0.addedByID != me) }.compactMap(\.tmdbKeyValue))
    }
    private var queue: [SearchResult] { model.visible(excluding: existingKeys) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Art", selection: $model.type) {
                    ForEach(MediaType.allCases) { Text($0.pluralLabel).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle("Entdecken")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { sortMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Einstellungen")
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { Task { await model.reloadIfNeeded() } }) {
                SettingsView()
            }
            .task { await model.reloadIfNeeded() }
            .onChange(of: model.type) { Task { await model.reload() } }
            .onChange(of: model.sort) { Task { await model.reload() } }
            .onChange(of: queue.count) { _, count in
                if count < 5 { Task { await model.loadMore() } }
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
        } else if let current = queue.first {
            let info = model.details[current.id].map(CardInfo.init(draft:)) ?? CardInfo(draft: TitleDraft(result: current))
            VStack(spacing: 16) {
                InfoCard(info: info) {
                    HStack {
                        Label(Providers.subscriptions.count == 1 ? Providers.subscriptions[0] : "Auf euren Diensten",
                              systemImage: "tv")
                        Spacer()
                        if let status = lastAdded {
                            Text(status).foregroundStyle(.tint)
                        }
                    }
                }
                .id(current.id)
                .transition(.opacity)
                .task(id: current.id) {
                    _ = await model.draft(for: current)
                    model.prefetch(queue.dropFirst().prefix(2))
                }

                ThumbsBar(disabled: busy, onNo: {
                    withAnimation { model.dismiss(current) }
                    lastAdded = nil
                }, onYes: {
                    Task { await thumbsUp(current) }
                }, onSeen: {
                    Task { await markSeen(current) }
                })
            }
            .padding([.horizontal, .bottom])
            .animation(.easeInOut(duration: 0.25), value: current.id)
        } else if model.isLoading {
            ProgressView().frame(maxHeight: .infinity)
        } else if let error = model.errorMessage {
            ContentUnavailableView {
                Label("Nichts geladen", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Erneut versuchen") { Task { await model.reload() } }
            }
        } else {
            ContentUnavailableView {
                Label("Alles gesichtet", systemImage: "checkmark.circle")
            } description: {
                Text("Für diese Auswahl gibt es keine weiteren Titel.")
            } actions: {
                Button("Ausgeblendete wieder zeigen") {
                    model.resetDismissed()
                    Task { await model.reload() }
                }
            }
        }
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

    private func markSeen(_ result: SearchResult) async {
        busy = true
        defer { busy = false }
        let draft = await model.draft(for: result)
        let title = PersistenceController.shared.markSeen(draft, by: identity)
        lastAdded = "„\(title.displayName)“ als gesehen abgelegt"
    }

    private func thumbsUp(_ result: SearchResult) async {
        busy = true
        defer { busy = false }
        let draft = await model.draft(for: result)
        let (outcome, title) = PersistenceController.shared.addOrMatch(draft, by: identity)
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
