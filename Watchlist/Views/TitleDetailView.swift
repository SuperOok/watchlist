import CoreData
import SwiftUI

struct TitleDetailView: View {
    @ObservedObject var title: WatchTitle
    /// Stimmen ändern den Titel selbst nicht; dieser Fetch hält Entscheidung und Status aktuell.
    @FetchRequest(sortDescriptors: []) private var votes: FetchedResults<Vote>

    @EnvironmentObject private var identity: Identity
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var refreshing = false
    @State private var errorMessage: String?

    private var persistence: PersistenceController { .shared }
    private var me: String { identity.memberID }

    var body: some View {
        let _ = votes.count
        List {
            Section {
                DetailHeader(title: title)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                Picker("Meine Entscheidung", selection: decisionBinding) {
                    Text("Will ich sehen").tag(Decision.yes)
                    Text("Eher nicht").tag(Decision.no)
                    Text("Gesehen").tag(Decision.seen)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Meine Entscheidung")
            } footer: {
                Text("Lässt sich jederzeit ändern. „Eher nicht“ legt den Titel im Archiv unter „Abgelehnt“ ab, „Gesehen“ unter „Gesehen“.")
            }
            .listRowBackground(Theme.card)

            if let summary = title.summary, !summary.isEmpty {
                Section("Worum geht's") { Text(summary) }
                    .listRowBackground(Theme.card)
            }

            Section("Infos") {
                if !title.castList.isEmpty {
                    LabeledContent("Hauptdarsteller", value: title.castList.joined(separator: "\n"))
                }
                if !title.genreList.isEmpty {
                    LabeledContent("Genre", value: title.genreList.joined(separator: ", "))
                }
                if !title.countryList.isEmpty {
                    LabeledContent(title.countryList.count == 1 ? "Produktionsland" : "Produktionsländer",
                                   value: title.countryList.joined(separator: ", "))
                }
                if let runtime = title.runtimeText { LabeledContent("Länge", value: runtime) }
                if let imdb = title.imdbRating, !imdb.isEmpty {
                    if let id = title.imdbID, !id.isEmpty, let url = URL(string: "https://www.imdb.com/title/\(id)/") {
                        Link(destination: url) { LabeledContent("IMDb", value: "\(imdb) / 10") }
                    } else {
                        LabeledContent("IMDb", value: "\(imdb) / 10")
                    }
                }
                if let rt = title.rtRating, !rt.isEmpty { LabeledContent("Rotten Tomatoes", value: rt) }
                if let link = title.trailerLink {
                    Link(destination: link) {
                        Label(title.hasDirectTrailer ? "Trailer auf YouTube" : "Trailer auf YouTube suchen",
                              systemImage: "play.rectangle.fill")
                    }
                }
                LabeledContent("Hinzugefügt von", value: title.addedByName ?? "?")
            }
            .listRowBackground(Theme.card)

            if title.decision(of: me) == .yes && !title.watched {
                Section {
                    HStack {
                        Text("Du")
                        Spacer()
                        InterestRating(value: title.interest(of: me)) { value in
                            persistence.setInterest(value, on: title, by: identity)
                        }
                    }
                    if let other = title.otherVote(than: me), other.decisionValue == .yes {
                        HStack {
                            Text(other.memberName ?? partnerName)
                            Spacer()
                            InterestRating(value: other.interest)
                        }
                    }
                    if title.isMatched {
                        HStack {
                            Text("Must-See-Score")
                            Spacer()
                            MustSeeBadge(score: title.mustSeeScore)
                        }
                    }
                } header: {
                    Text("Vorfreude")
                } footer: {
                    Text(title.isMatched
                         ? "Haben beide ihre Vorfreude angegeben, entsteht ein gemeinsamer Score von 0 bis 100. Er ist nur hoch, wenn beide wirklich wollen."
                         : "Sobald \(partnerName) auch „Will ich sehen“ wählt, entsteht daraus euer Must-See-Score.")
                }
                .listRowBackground(Theme.card)
            }

            Section("Status") {
                if let status = title.statusText(me: me, partner: partnerName) {
                    Text(status)
                }
                if let other = title.otherVote(than: me) {
                    LabeledContent(other.memberName ?? partnerName, value: Self.label(for: other.decisionValue))
                }
                Button {
                    persistence.setWatched(!title.watched, on: title)
                } label: {
                    Label(title.watched ? "Doch nicht gesehen" : "Als gesehen markieren",
                          systemImage: title.watched ? "arrow.uturn.backward" : "checkmark.circle")
                }
            }
            .listRowBackground(Theme.card)

            Section("Bewertungen") {
                HStack {
                    Text("Du")
                    Spacer()
                    if let myVote = title.vote(of: me) {
                        VoteStars(vote: myVote) { stars in
                            persistence.setStars(stars, on: title, by: identity)
                        }
                    } else {
                        StarRating(value: 0) { stars in
                            persistence.setStars(stars, on: title, by: identity)
                        }
                    }
                }
                ForEach(title.voteList.filter { $0.memberID != me }) { vote in
                    HStack {
                        Text(vote.memberName ?? "?")
                        Spacer()
                        VoteStars(vote: vote)
                    }
                }
            }
            .listRowBackground(Theme.card)

            Section {
                Button {
                    Task { await refresh() }
                } label: {
                    if refreshing { FilmReelSpinner(size: 22) } else { Label("Infos aktualisieren", systemImage: "arrow.clockwise") }
                }
                .disabled(refreshing || !(MetadataService.current.hasTMDB || MetadataService.current.hasOMDb))
                Button("Löschen", role: .destructive) { confirmDelete = true }
            } footer: {
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            }
            .listRowBackground(Theme.card)
        }
        .themedListBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Bearbeiten") { editing = true }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                TitleFormView(draft: TitleDraft(from: title), saveLabel: "Sichern") { draft in
                    persistence.update(title, with: draft)
                    editing = false
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { editing = false } }
                }
            }
        }
        .confirmationDialog("„\(title.displayName)“ für euch beide löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                dismiss()
                persistence.delete(title)
            }
        }
    }

    private var partnerName: String { Partner.name(from: [title], me: me) }

    private static func label(for decision: Decision) -> String {
        switch decision {
        case .undecided: return "noch offen"
        case .yes: return "will ich sehen"
        case .no: return "eher nicht"
        case .seen: return "schon gesehen"
        }
    }

    private var decisionBinding: Binding<Decision> {
        Binding(
            get: { title.vote(of: me)?.decisionValue ?? .undecided },
            set: { persistence.setDecision($0, on: title, by: identity) }
        )
    }

    private func refresh() async {
        refreshing = true
        defer { refreshing = false }
        errorMessage = nil
        let service = MetadataService.current
        do {
            var draft: TitleDraft
            if service.hasTMDB, title.tmdbID > 0 {
                draft = try await service.details(tmdbID: Int(title.tmdbID), type: title.kind)
                // Manuell gewählte Dienste behalten, falls TMDB keine kennt.
                if draft.providers.isEmpty { draft.providers = title.providerList }
            } else {
                draft = TitleDraft(from: title)
                try await service.enrichWithOMDb(&draft)
            }
            persistence.update(title, with: draft)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Kopf der Detailansicht: Szenenbild, weich in den Hintergrund ausgeblendet,
/// davor das Poster mit Titel und Eckdaten.
private struct DetailHeader: View {
    @ObservedObject var title: WatchTitle
    @State private var backdrop: URL?

    private var info: CardInfo { CardInfo(title: title) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                backdropView
                    .frame(height: 190)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay {
                        LinearGradient(stops: [.init(color: .clear, location: 0.35),
                                               .init(color: Theme.background, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                HStack(alignment: .bottom, spacing: 14) {
                    PosterView(url: title.posterLink, width: 92)
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title.displayName)
                            .font(.title2.weight(.semibold))
                            .fontDesign(.serif)
                            .lineLimit(3)
                        Text(info.metaLine)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 4)
                }
                .padding(.horizontal, 14)
                .offset(y: 46)
            }
            .padding(.bottom, 46)

            VStack(alignment: .leading, spacing: 8) {
                RatingsLine(title: title)
                if !info.genres.isEmpty {
                    Text(info.genres.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !title.providerList.isEmpty {
                    FlowLayout {
                        ForEach(title.providerList, id: \.self) { ProviderBadge(name: $0) }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
        .task(id: title.tmdbID) { await loadBackdrop() }
    }

    @ViewBuilder private var backdropView: some View {
        if let backdrop {
            AsyncImage(url: backdrop) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Theme.nightGradient
                }
            }
        } else {
            // Ohne Szenenbild: Nachtblau mit stark vergrößertem, weichgezeichnetem Poster.
            ZStack {
                Theme.nightGradient
                AsyncImage(url: title.posterLink) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill().blur(radius: 30).opacity(0.55)
                    }
                }
            }
        }
    }

    private func loadBackdrop() async {
        guard title.tmdbID > 0 else { return }
        let key = tmdbKey(title.kind, Int(title.tmdbID))
        if let cached = BackdropCache.urls[key] { backdrop = cached; return }
        let url = try? await MetadataService.current.backdropURL(tmdbID: Int(title.tmdbID), type: title.kind)
        BackdropCache.urls[key] = url
        backdrop = url
    }
}

@MainActor
private enum BackdropCache {
    static var urls: [String: URL?] = [:]
}
