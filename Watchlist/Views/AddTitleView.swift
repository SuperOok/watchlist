import SwiftUI

struct AddTitleView: View {
    @EnvironmentObject private var identity: Identity
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var searching = false
    @State private var loadingDetails = false
    @State private var errorMessage: String?
    @State private var draft: TitleDraft?

    private let service = MetadataService.current

    var body: some View {
        NavigationStack {
            List {
                if service.hasTMDB {
                    Section {
                        ForEach(results) { result in
                            Button { Task { await pick(result) } } label: { SearchResultRow(result: result) }
                                .tint(.primary)
                        }
                    } footer: {
                        if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                    }
                } else {
                    Section {
                        Text("Für die Suche mit Postern, Streaming-Diensten und Trailern einen TMDB-API-Key in den Einstellungen hinterlegen.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button {
                        draft = TitleDraft(name: query)
                    } label: {
                        Label("Manuell eingeben", systemImage: "square.and.pencil")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .overlay {
                if searching || loadingDetails {
                    FilmReelLoading(text: loadingDetails ? "Lade Details …" : "Suche …")
                        .background(.background.opacity(0.6))
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: service.hasTMDB ? "Film oder Serie suchen" : "Titel")
            .task(id: query) {
                guard service.hasTMDB else { return }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                await runSearch()
            }
            .themedListBackground()
            .navigationTitle("Titel hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $draft) { initial in
                TitleFormView(draft: initial, saveLabel: "Hinzufügen") { final in
                    PersistenceController.shared.addTitle(final, by: identity)
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
        }
    }

    private func runSearch() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; return }
        searching = true
        defer { searching = false }
        do {
            results = try await service.search(text)
            errorMessage = results.isEmpty ? "Nichts gefunden." : nil
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func pick(_ result: SearchResult) async {
        loadingDetails = true
        defer { loadingDetails = false }
        do {
            draft = try await service.details(tmdbID: result.tmdbID, type: result.mediaType)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SearchResultRow: View {
    let result: SearchResult

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(url: URL(string: result.posterURL), width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.name).font(.headline)
                Text([result.year, result.mediaType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                Text(result.overview).font(.caption).lineLimit(2).foregroundStyle(.secondary)
            }
        }
    }
}

struct TitleFormView: View {
    @State var draft: TitleDraft
    let saveLabel: String
    let onSave: (TitleDraft) -> Void

    @State private var enriching = false
    @State private var message: String?

    private var providerChoices: [String] {
        Providers.all + draft.providers.filter { !Providers.all.contains($0) }
    }

    var body: some View {
        Form {
            Section("Titel") {
                TextField("Titel", text: $draft.name)
                Picker("Art", selection: $draft.mediaType) {
                    ForEach(MediaType.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("Jahr", text: $draft.year).keyboardType(.numberPad)
            }
            .listRowBackground(Theme.card)

            Section("Streaming-Dienst") {
                ForEach(providerChoices, id: \.self) { provider in
                    Button {
                        if let i = draft.providers.firstIndex(of: provider) {
                            draft.providers.remove(at: i)
                        } else {
                            draft.providers.append(provider)
                        }
                    } label: {
                        HStack {
                            Text(provider).foregroundStyle(.primary)
                            Spacer()
                            if draft.providers.contains(provider) {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)

            Section("Details") {
                TextField("Genres, kommagetrennt", text: $draft.genres)
                TextField("Produktionsland, kommagetrennt", text: $draft.countries)
                TextField("Hauptdarsteller, kommagetrennt", text: $draft.cast)
                Stepper(value: $draft.runtimeMinutes, in: 0...600, step: 5) {
                    LabeledContent(draft.mediaType == .series ? "Länge pro Folge" : "Länge",
                                   value: draft.runtimeMinutes > 0 ? "\(draft.runtimeMinutes) min" : "–")
                }
                if draft.mediaType == .series {
                    Stepper(value: $draft.seasons, in: 0...50) {
                        LabeledContent("Staffeln", value: draft.seasons > 0 ? "\(draft.seasons)" : "–")
                    }
                }
                TextField("IMDb-Bewertung (z. B. 7.8)", text: $draft.imdbRating).keyboardType(.decimalPad)
                TextField("Rotten Tomatoes (z. B. 91%)", text: $draft.rtRating)
                TextField("YouTube-Trailer-Link", text: $draft.trailerURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .listRowBackground(Theme.card)

            Section("Kurze Zusammenfassung") {
                TextField("Worum geht's?", text: $draft.summary, axis: .vertical)
                    .lineLimit(3...10)
            }
            .listRowBackground(Theme.card)

            if MetadataService.current.hasOMDb {
                Section {
                    Button {
                        Task { await enrich() }
                    } label: {
                        if enriching { FilmReelSpinner(size: 22) } else {
                            Label("Bewertungen & Infos von OMDb holen", systemImage: "wand.and.stars")
                        }
                    }
                    .disabled(enriching || draft.name.isEmpty)
                } footer: {
                    if let message { Text(message) }
                }
                .listRowBackground(Theme.card)
            }
        }
        .themedListBackground()
        .navigationTitle(draft.name.isEmpty ? "Neuer Titel" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(saveLabel) { onSave(draft) }
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func enrich() async {
        enriching = true
        defer { enriching = false }
        do {
            var copy = draft
            try await MetadataService.current.enrichWithOMDb(&copy)
            draft = copy
            message = "Ergänzt."
        } catch {
            message = error.localizedDescription
        }
    }
}
