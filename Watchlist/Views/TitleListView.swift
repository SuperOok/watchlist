import CoreData
import SwiftUI

enum ListKind {
    case shared, personal, archive

    var navigationTitle: String {
        switch self {
        case .shared: return "Gemeinsam"
        case .personal: return "Einzeln"
        case .archive: return "Archiv"
        }
    }
}

/// Sortierung der gemeinsamen Liste.
enum SharedSort: String, CaseIterable, Identifiable {
    case mustSee, recent, alphabetical
    var id: String { rawValue }
    var label: String {
        switch self {
        case .mustSee: return "Must-See-Score"
        case .recent: return "Zuletzt hinzugefügt"
        case .alphabetical: return "Alphabetisch"
        }
    }
}

enum ArchiveSection: Hashable { case seen, rejected }
enum ArchiveScope: Hashable { case together, mine, partner }

enum ArchiveSort: String, CaseIterable, Identifiable {
    case recent, rating, ratedAt, alphabetical
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: return "Zuletzt hinzugefügt"
        case .rating: return "Bewertung"
        case .ratedAt: return "Bewertet am"
        case .alphabetical: return "Alphabetisch"
        }
    }
}

struct TitleListView: View {
    let kind: ListKind

    @EnvironmentObject private var identity: Identity
    @FetchRequest(sortDescriptors: [SortDescriptor(\WatchTitle.addedAt, order: .reverse)], animation: .default)
    private var titles: FetchedResults<WatchTitle>
    @FetchRequest(sortDescriptors: []) private var votes: FetchedResults<Vote>

    @State private var provider: String?
    @State private var showPartnerList = false
    @State private var section = ArchiveSection.seen
    @State private var scope = ArchiveScope.mine
    @State private var sort = ArchiveSort.recent
    @State private var sharedSort = SharedSort.mustSee
    @State private var showAdd = false
    @State private var searchText = ""

    private var me: String { identity.memberID }
    private var partner: String { Partner.name(from: titles, me: me) }
    private var persistence: PersistenceController { .shared }

    /// ID der anderen Person, abgeleitet aus vorhandenen Einträgen.
    private var partnerID: String? {
        for t in titles {
            if let id = t.addedByID, id != me { return id }
            if let id = t.voteList.first(where: { $0.memberID != me })?.memberID { return id }
        }
        return nil
    }

    /// Person, deren Archiv gezeigt wird (nil = gemeinsam gesehen).
    private var archiveMember: String? {
        switch effectiveScope {
        case .together: return nil
        case .mine: return me
        case .partner: return partnerID ?? "–"
        }
    }

    private var effectiveScope: ArchiveScope {
        section == .rejected && scope == .together ? .mine : scope
    }

    private var baseList: [WatchTitle] {
        _ = votes.count // Stimmen-Änderungen lösen Neuberechnung aus
        switch kind {
        case .shared:
            return sortedShared(titles.filter { !$0.watched && $0.isMatched })
        case .personal:
            let member = showPartnerList ? partnerID : me
            guard let member else { return [] }
            return titles.filter { !$0.watched && !$0.isMatched && $0.decision(of: member) == .yes }
        case .archive:
            return sorted(archiveList)
        }
    }

    private var archiveList: [WatchTitle] {
        switch (section, effectiveScope) {
        case (.seen, .together):
            return titles.filter(\.watched)
        case (.seen, _):
            guard let member = archiveMember else { return [] }
            return titles.filter { $0.hasSeen(member) }
        case (.rejected, _):
            guard let member = archiveMember else { return [] }
            return titles.filter { $0.hasRejected(member) }
        }
    }

    /// Must-See: erst Titel mit Score (absteigend), dann solche, bei denen nur eine Person
    /// ihre Vorfreude angegeben hat, zuletzt der Rest – jeweils neueste zuerst.
    private func sortedShared(_ list: [WatchTitle]) -> [WatchTitle] {
        func alphabetical(_ a: WatchTitle, _ b: WatchTitle) -> Bool {
            a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
        }
        switch sharedSort {
        case .recent:
            return list // Fetch ist bereits nach Datum sortiert.
        case .alphabetical:
            return list.sorted(by: alphabetical)
        case .mustSee:
            func key(_ t: WatchTitle) -> (Int, Int) {
                if let score = t.mustSeeScore { return (2, score) }
                let partial = t.voteList.map { Int($0.interest) }.max() ?? 0
                return (partial > 0 ? 1 : 0, partial)
            }
            return list.enumerated().sorted { a, b in
                let (ka, kb) = (key(a.element), key(b.element))
                if ka != kb { return ka > kb }
                return a.offset < b.offset
            }.map(\.element)
        }
    }

    private func sorted(_ list: [WatchTitle]) -> [WatchTitle] {
        let member = effectiveScope == .together ? nil : archiveMember
        func recent(_ t: WatchTitle) -> Date {
            if member == nil { return t.watchedAt ?? .distantPast }
            return t.vote(of: member!)?.updatedAt ?? .distantPast
        }
        func alphabetical(_ a: WatchTitle, _ b: WatchTitle) -> Bool {
            a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
        }
        switch sort {
        case .recent:
            return list.sorted { recent($0) > recent($1) }
        case .alphabetical:
            return list.sorted(by: alphabetical)
        case .rating:
            return list.sorted {
                let (a, b) = ($0.rating(of: member), $1.rating(of: member))
                return a != b ? a > b : alphabetical($0, $1)
            }
        case .ratedAt:
            return list.sorted {
                let (a, b) = ($0.ratedAt(of: member) ?? .distantPast, $1.ratedAt(of: member) ?? .distantPast)
                return a != b ? a > b : alphabetical($0, $1)
            }
        }
    }

    private var filtered: [WatchTitle] {
        var list = baseList
        if let provider { list = list.filter { $0.providerList.contains(provider) } }
        if !searchText.isEmpty {
            list = list.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }
        }
        return list
    }

    private var availableProviders: [String] {
        let present = Set(baseList.flatMap(\.providerList))
        let known = Providers.all.filter(present.contains)
        let other = present.subtracting(known).sorted()
        return known + other
    }

    var body: some View {
        NavigationStack {
            List {
                pickers
                ForEach(filtered) { title in
                    NavigationLink {
                        TitleDetailView(title: title)
                    } label: {
                        row(for: title)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            persistence.setWatched(!title.watched, on: title)
                        } label: {
                            Label(title.watched ? "Ungesehen" : "Zusammen gesehen",
                                  systemImage: title.watched ? "arrow.uturn.backward" : "checkmark")
                        }
                        .tint(.accentColor)
                    }
                    .swipeActions(edge: .trailing) { decisionSwipeActions(for: title) }
                    .listRowBackground(Theme.card)
                }
            }
            .themedListBackground()
            .overlay {
                if filtered.isEmpty { emptyState }
            }
            .navigationTitle(kind.navigationTitle)
            .searchable(text: $searchText, prompt: "In der Liste suchen")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { providerMenu }
                if kind == .archive {
                    ToolbarItem(placement: .topBarTrailing) { sortMenu }
                } else {
                    if kind == .shared {
                        ToolbarItem(placement: .topBarTrailing) { sharedSortMenu }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showAdd = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Titel hinzufügen")
                    }
                }
            }
            .sheet(isPresented: $showAdd) { AddTitleView() }
        }
    }

    @ViewBuilder private var pickers: some View {
        switch kind {
        case .shared:
            EmptyView()
        case .personal:
            Picker("Liste", selection: $showPartnerList) {
                Text("Meine").tag(false)
                Text(partner).tag(true)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        case .archive:
            VStack(spacing: 10) {
                Picker("Bereich", selection: $section) {
                    Text("Gesehen").tag(ArchiveSection.seen)
                    Text("Abgelehnt").tag(ArchiveSection.rejected)
                }
                .pickerStyle(.segmented)
                Picker("Person", selection: $scope) {
                    if section == .seen { Text("Zusammen").tag(ArchiveScope.together) }
                    Text("Ich").tag(ArchiveScope.mine)
                    Text(partner).tag(ArchiveScope.partner)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .onChange(of: section) { _, new in
                if new == .rejected, scope == .together { scope = .mine }
            }
        }
    }

    @ViewBuilder private func row(for title: WatchTitle) -> some View {
        if kind == .archive {
            if section == .seen, effectiveScope == .together {
                WatchedRow(title: title, me: me)
            } else {
                ArchiveRow(title: title,
                           member: archiveMember ?? me,
                           editable: effectiveScope == .mine,
                           showRating: section == .seen)
            }
        } else if kind == .shared {
            TitleRow(title: title, me: me, partner: partner, interest: .init(
                mine: title.interest(of: me),
                partner: title.otherVote(than: me)?.interest ?? 0,
                score: title.mustSeeScore,
                onChange: { persistence.setInterest($0, on: title, by: identity) }
            ))
        } else {
            TitleRow(title: title, me: me, partner: partner)
        }
    }

    /// Schnelles Ändern der eigenen Entscheidung per Wischgeste nach links.
    @ViewBuilder private func decisionSwipeActions(for title: WatchTitle) -> some View {
        let current = title.decision(of: me)
        if current != .yes {
            Button {
                persistence.setDecision(.yes, on: title, by: identity)
            } label: { Label("Will ich sehen", systemImage: "hand.thumbsup") }
                .tint(.accentColor)
        }
        if current != .seen {
            Button {
                persistence.setDecision(.seen, on: title, by: identity)
            } label: { Label("Schon gesehen", systemImage: "eye") }
                .tint(.gray)
        }
        if current != .no {
            Button {
                persistence.setDecision(.no, on: title, by: identity)
            } label: { Label("Eher nicht", systemImage: "hand.thumbsdown") }
                .tint(.orange)
        }
    }

    private var sharedSortMenu: some View {
        Menu {
            Picker("Sortierung", selection: $sharedSort) {
                ForEach(SharedSort.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sortieren")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortierung", selection: $sort) {
                ForEach(ArchiveSort.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sortieren")
    }

    private var providerMenu: some View {
        Menu {
            Button {
                provider = nil
            } label: {
                if provider == nil { Label("Alle Dienste", systemImage: "checkmark") } else { Text("Alle Dienste") }
            }
            ForEach(availableProviders, id: \.self) { p in
                Button {
                    provider = p
                } label: {
                    if provider == p { Label(p, systemImage: "checkmark") } else { Text(p) }
                }
            }
        } label: {
            Image(systemName: provider == nil
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("Nach Streaming-Dienst filtern")
    }

    @ViewBuilder private var emptyState: some View {
        if provider != nil || !searchText.isEmpty {
            ContentUnavailableView.search
        } else {
            switch kind {
            case .shared:
                ContentUnavailableView("Noch keine Matches", systemImage: "person.2",
                                       description: Text("Titel, die ihr beide sehen wollt, landen hier. Mit den Flammen gebt ihr eure Vorfreude an – daraus entsteht euer Must-See-Score."))
            case .personal:
                ContentUnavailableView("Leer", systemImage: "tray",
                                       description: Text(showPartnerList
                                           ? "\(partner) hat keine offenen Einzeltitel."
                                           : "Mit + einen Titel hinzufügen. \(partner) bekommt ihn vorgeschlagen."))
            case .archive:
                switch (section, effectiveScope) {
                case (.seen, .together):
                    ContentUnavailableView("Noch nichts zusammen gesehen", systemImage: "checkmark.circle",
                                           description: Text("In einer Liste nach rechts wischen oder im Eintrag „Als gesehen markieren“ wählen."))
                case (.seen, .mine):
                    ContentUnavailableView("Noch nichts als gesehen markiert", systemImage: "eye",
                                           description: Text("Titel, die du mit „Schon gesehen“ markierst, landen hier und lassen sich bewerten."))
                case (.seen, .partner):
                    ContentUnavailableView("Archiv von \(partner) ist leer", systemImage: "eye",
                                           description: Text("Hier erscheint, was \(partner) schon gesehen hat."))
                case (.rejected, .partner):
                    ContentUnavailableView("Nichts abgelehnt", systemImage: "hand.thumbsdown",
                                           description: Text("Hier erscheint, was \(partner) abgelehnt hat."))
                case (.rejected, _):
                    ContentUnavailableView("Nichts abgelehnt", systemImage: "hand.thumbsdown",
                                           description: Text("Titel, bei denen du „Eher nicht“ wählst, landen hier. Die Entscheidung lässt sich jederzeit ändern."))
                }
            }
        }
    }
}

private struct WatchedRow: View {
    @ObservedObject var title: WatchTitle
    let me: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(url: title.posterLink, width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.displayName).font(.headline).fontDesign(.serif)
                if let date = title.watchedAt {
                    Text("Gesehen am \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(title.voteList.sorted { ($0.memberID == me ? 0 : 1) < ($1.memberID == me ? 0 : 1) }) { vote in
                    HStack {
                        Text(vote.memberName ?? "?").font(.caption)
                        VoteStars(vote: vote).font(.caption2)
                    }
                }
            }
        }
    }
}

/// Zeile im persönlichen Archiv („Gesehen“ oder „Abgelehnt“).
private struct ArchiveRow: View {
    @ObservedObject var title: WatchTitle
    let member: String
    let editable: Bool
    let showRating: Bool

    @EnvironmentObject private var identity: Identity

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(url: title.posterLink, width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.displayName).font(.headline).fontDesign(.serif)
                if !title.metaLine.isEmpty {
                    Text(title.metaLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let vote = title.vote(of: member) {
                    VoteLine(vote: vote, showRating: showRating, onChange: editable ? { stars in
                        PersistenceController.shared.setStars(stars, on: title, by: identity)
                    } : nil)
                }
            }
        }
    }
}

/// Sterne und Datum einer Stimme; beobachtet die Stimme selbst, damit Änderungen sofort sichtbar sind.
private struct VoteLine: View {
    @ObservedObject var vote: Vote
    let showRating: Bool
    let onChange: ((Int16) -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            if showRating {
                StarRating(value: vote.stars, onChange: onChange).font(.caption)
            }
            if let date = (showRating ? vote.ratedAt : nil) ?? vote.updatedAt {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
