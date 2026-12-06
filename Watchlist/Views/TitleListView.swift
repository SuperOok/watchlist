import CoreData
import SwiftUI

enum ListKind {
    case shared, personal, watched

    var navigationTitle: String {
        switch self {
        case .shared: return "Gemeinsam"
        case .personal: return "Einzeln"
        case .watched: return "Gesehen"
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
    @State private var watchedScope = WatchedScope.together
    @State private var showAdd = false
    @State private var searchText = ""

    private var me: String { identity.memberID }
    private var partner: String { Partner.name(from: titles, me: me) }

    private var baseList: [WatchTitle] {
        _ = votes.count // Stimmen-Änderungen lösen Neuberechnung aus
        switch kind {
        case .shared:
            return titles.filter { !$0.watched && $0.isMatched }
        case .personal:
            return titles.filter {
                !$0.watched && !$0.isMatched && !$0.isArchiveOnly
                    && (showPartnerList ? $0.addedByID != me : $0.addedByID == me)
            }
        case .watched:
            switch watchedScope {
            case .together:
                return titles.filter(\.watched)
                    .sorted { ($0.watchedAt ?? .distantPast) > ($1.watchedAt ?? .distantPast) }
            case .mine, .partner:
                let member = watchedScope == .mine ? me : partnerID
                guard let member else { return [] }
                return titles.filter { $0.hasSeen(member) }
                    .sorted { seenDate($0, member) > seenDate($1, member) }
            }
        }
    }

    /// ID der anderen Person, abgeleitet aus vorhandenen Einträgen.
    private var partnerID: String? {
        for t in titles {
            if let id = t.addedByID, id != me { return id }
            if let id = t.voteList.first(where: { $0.memberID != me })?.memberID { return id }
        }
        return nil
    }

    private func seenDate(_ title: WatchTitle, _ member: String) -> Date {
        title.vote(of: member)?.updatedAt ?? .distantPast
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
                if kind == .personal {
                    Picker("Liste", selection: $showPartnerList) {
                        Text("Meine").tag(false)
                        Text(partner).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if kind == .watched {
                    Picker("Liste", selection: $watchedScope) {
                        Text("Zusammen").tag(WatchedScope.together)
                        Text("Ich").tag(WatchedScope.mine)
                        Text(partner).tag(WatchedScope.partner)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                ForEach(filtered) { title in
                    NavigationLink {
                        TitleDetailView(title: title)
                    } label: {
                        if kind == .watched, watchedScope != .together {
                            ArchiveRow(title: title, member: watchedScope == .mine ? me : (partnerID ?? ""))
                        } else if kind == .watched {
                            WatchedRow(title: title, me: me)
                        } else {
                            TitleRow(title: title, me: me, partner: partner)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            PersistenceController.shared.setWatched(!title.watched, on: title)
                        } label: {
                            Label(title.watched ? "Ungesehen" : "Gesehen",
                                  systemImage: title.watched ? "arrow.uturn.backward" : "checkmark")
                        }
                        .tint(.accentColor)
                    }
                }
            }
            .overlay {
                if filtered.isEmpty { emptyState }
            }
            .navigationTitle(kind.navigationTitle)
            .searchable(text: $searchText, prompt: "In der Liste suchen")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { providerMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Titel hinzufügen")
                }
            }
            .sheet(isPresented: $showAdd) { AddTitleView() }
        }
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
                                       description: Text("Titel, die ihr beide sehen wollt, landen hier."))
            case .personal:
                ContentUnavailableView("Leer", systemImage: "tray",
                                       description: Text(showPartnerList
                                           ? "\(partner) hat keine offenen Einzeltitel."
                                           : "Mit + einen Titel hinzufügen. \(partner) bekommt ihn im Feed vorgeschlagen."))
            case .watched:
                switch watchedScope {
                case .together:
                    ContentUnavailableView("Noch nichts zusammen gesehen", systemImage: "checkmark.circle",
                                           description: Text("Nach links wischen oder im Detail „Als gesehen markieren“ wählen."))
                case .mine:
                    ContentUnavailableView("Dein Archiv ist leer", systemImage: "eye",
                                           description: Text("Titel, die du bei Vorschlägen oder Entdecken mit „Schon gesehen“ markierst, landen hier."))
                case .partner:
                    ContentUnavailableView("Archiv von \(partner) ist leer", systemImage: "eye",
                                           description: Text("Hier erscheint, was \(partner) schon gesehen hat."))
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
                Text(title.displayName).font(.headline)
                if let date = title.watchedAt {
                    Text("Gesehen am \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(title.voteList.sorted { ($0.memberID == me ? 0 : 1) < ($1.memberID == me ? 0 : 1) }) { vote in
                    HStack {
                        Text(vote.memberName ?? "?").font(.caption)
                        StarRating(value: vote.stars).font(.caption2)
                    }
                }
            }
        }
    }
}

enum WatchedScope: Hashable {
    case together, mine, partner
}

/// Zeile im persönlichen Archiv „Schon gesehen“.
private struct ArchiveRow: View {
    @ObservedObject var title: WatchTitle
    let member: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(url: title.posterLink, width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.displayName).font(.headline).fontDesign(.serif)
                if !title.metaLine.isEmpty {
                    Text(title.metaLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let vote = title.vote(of: member) {
                    HStack {
                        StarRating(value: vote.stars).font(.caption2)
                        if let date = vote.updatedAt {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
