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
                HStack(alignment: .top, spacing: 16) {
                    PosterView(url: title.posterLink, width: 110)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title.displayName).font(.title2.weight(.semibold)).fontDesign(.serif)
                        Text(title.metaLine).font(.subheadline).foregroundStyle(.secondary)
                        RatingsLine(title: title)
                        FlowLayout {
                            ForEach(title.providerList, id: \.self) { ProviderBadge(name: $0) }
                        }
                    }
                }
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

            if let summary = title.summary, !summary.isEmpty {
                Section("Worum geht's") { Text(summary) }
            }

            Section("Infos") {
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
        }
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
