import Foundation

/// Übernimmt Titel, die über die Share Extension gemerkt wurden.
@MainActor
enum ShareImporter {
    private static var running = false

    static func importPending(identity: Identity) async {
        guard identity.isReady, !running else { return }
        let pending = ShareInbox.load()
        guard !pending.isEmpty else { return }
        running = true
        defer { running = false }

        let service = MetadataService.current
        var done: [PendingImport] = []
        for item in pending {
            var draft = TitleDraft(name: item.name)
            draft.mediaType = item.mediaType
            if item.tmdbID > 0 {
                draft.tmdbID = item.tmdbID
                if service.hasTMDB, let full = try? await service.details(tmdbID: item.tmdbID, type: item.mediaType) {
                    draft = full
                }
            } else if service.hasOMDb {
                try? await service.enrichWithOMDb(&draft)
            }
            if let provider = item.provider, !draft.providers.contains(provider) {
                draft.providers.insert(provider, at: 0)
            }
            PersistenceController.shared.addOrMatch(draft, by: identity)
            done.append(item)
        }
        ShareInbox.remove(done)
        appLog.info("\(done.count) geteilte Titel übernommen")
    }
}
