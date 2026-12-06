import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Einstieg der Share Extension: liest Link/Text aus der teilenden App und zeigt die Auswahl.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel()
        model.onFinish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        model.onCancel = { [weak self] in
            self?.extensionContext?.cancelRequest(withError: NSError(domain: "Watchlist", code: NSUserCancelledError))
        }

        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)

        Task { await model.load(from: extensionContext?.inputItems as? [NSExtensionItem] ?? []) }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    @Published var query = ""
    @Published var provider: String?
    @Published var mediaType: MediaType = .movie
    @Published private(set) var results: [SearchResult] = []
    @Published private(set) var searching = false
    @Published private(set) var loaded = false
    @Published var message: String?
    @Published private(set) var saved: String?

    var onFinish: () -> Void = {}
    var onCancel: () -> Void = {}

    let service = MetadataService.current

    func load(from items: [NSExtensionItem]) async {
        var text = items.compactMap { $0.attributedContentText?.string }.joined(separator: " ")
        var url: URL?
        for item in items {
            for provider in item.attachments ?? [] {
                if url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let value = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) {
                    url = value as? URL
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let value = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier),
                   let s = value as? String {
                    text += " " + s
                }
            }
        }
        let parsed = ShareParser.parse(text: text, url: url)
        query = parsed.query
        provider = parsed.provider
        loaded = true
        await search()
    }

    func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard service.hasTMDB, q.count >= 2 else { results = []; return }
        searching = true
        defer { searching = false }
        do {
            results = try await service.search(q)
            message = results.isEmpty ? "Nichts gefunden – Suchbegriff anpassen." : nil
        } catch {
            message = error.localizedDescription
        }
    }

    func pick(_ result: SearchResult) {
        ShareInbox.append(PendingImport(tmdbID: result.tmdbID, mediaType: result.mediaType,
                                        name: result.name, provider: provider))
        finish(with: result.name)
    }

    func saveManually() {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        ShareInbox.append(PendingImport(tmdbID: 0, mediaType: mediaType, name: name, provider: provider))
        finish(with: name)
    }

    private func finish(with name: String) {
        saved = name
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            onFinish()
        }
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        NavigationStack {
            Group {
                if let saved = model.saved {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                        Text("„\(saved)“ gemerkt").font(.headline)
                        Text("Wird beim nächsten Öffnen von WatchlistMatch übernommen.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    form
                }
            }
            .navigationTitle("Zu WatchlistMatch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { model.onCancel() }
                }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                TextField("Titel", text: $model.query)
                    .submitLabel(.search)
                    .onSubmit { Task { await model.search() } }
                if let provider = model.provider {
                    LabeledContent("Dienst", value: provider)
                }
            } footer: {
                if !model.loaded { Text("Lese geteilten Inhalt …") }
            }

            if model.service.hasTMDB {
                Section("Treffer") {
                    if model.searching {
                        FilmReelSpinner(size: 22)
                    }
                    ForEach(model.results.prefix(8)) { result in
                        Button { model.pick(result) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                AsyncImage(url: URL(string: result.posterURL)) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    Rectangle().fill(.quaternary)
                                }
                                .frame(width: 40, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.name).font(.headline).foregroundStyle(.primary)
                                    Text([result.year, result.mediaType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let message = model.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Picker("Art", selection: $model.mediaType) {
                    ForEach(MediaType.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Button("Ohne Treffer merken") { model.saveManually() }
                    .disabled(model.query.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: {
                Text(model.service.hasTMDB
                     ? "Falls kein Treffer passt, wird nur der Titel gemerkt und lässt sich in der App ergänzen."
                     : "Ohne TMDB-Key in der App wird nur der Titel gemerkt.")
            }
        }
    }
}
