import CloudKit
import CoreData
import os

let appLog = Logger(subsystem: "de.hfuhrmann.Watchlist", category: "app")

/// Core Data + CloudKit mit zwei Stores:
/// - privater Store: eigene Daten; wer die Liste teilt, besitzt den Haushalt hier.
/// - geteilter Store: Haushalt der anderen Person, nach Annahme der Einladung.
@MainActor
final class PersistenceController {
    static let shared = PersistenceController()
    static let cloudKitContainerID = "iCloud.de.hfuhrmann.Watchlist"

    let container: NSPersistentCloudKitContainer
    private(set) var privateStore: NSPersistentStore?
    private(set) var sharedStore: NSPersistentStore?
    lazy var ckContainer = CKContainer(identifier: Self.cloudKitContainerID)

    var viewContext: NSManagedObjectContext { container.viewContext }

    private var remoteChangeObserver: NSObjectProtocol?

    private init() {
        container = NSPersistentCloudKitContainer(name: "Watchlist")
        let dir = NSPersistentContainer.defaultDirectoryURL()
        let privateDesc = NSPersistentStoreDescription(url: dir.appendingPathComponent("private.sqlite"))
        let sharedDesc = NSPersistentStoreDescription(url: dir.appendingPathComponent("shared.sqlite"))

        for desc in [privateDesc, sharedDesc] {
            desc.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            desc.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        }
        let privateOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: Self.cloudKitContainerID)
        privateOptions.databaseScope = .private
        privateDesc.cloudKitContainerOptions = privateOptions

        let sharedOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: Self.cloudKitContainerID)
        sharedOptions.databaseScope = .shared
        sharedDesc.cloudKitContainerOptions = sharedOptions

        container.persistentStoreDescriptions = [privateDesc, sharedDesc]
        _ = SyncMonitor.shared // vor dem Laden, damit Einrichtungsfehler erfasst werden
        container.loadPersistentStores { desc, error in
            if let error {
                appLog.error("Store \(desc.url?.lastPathComponent ?? "?") konnte nicht geladen werden: \(error.localizedDescription)")
            }
        }

        let coordinator = container.persistentStoreCoordinator
        privateStore = coordinator.persistentStore(for: privateDesc.url!)
        sharedStore = coordinator.persistentStore(for: sharedDesc.url!)

        viewContext.automaticallyMergesChangesFromParent = true
        viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        viewContext.transactionAuthor = "app"

        remoteChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange, object: coordinator, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.consolidateIntoSharedHousehold()
                self?.mergeDuplicateTitles()
            }
        }
    }

    func save() {
        guard viewContext.hasChanges else { return }
        do {
            try viewContext.save()
        } catch {
            appLog.error("Speichern fehlgeschlagen: \(error.localizedDescription)")
            viewContext.rollback()
        }
    }

    // MARK: - Haushalt

    private func fetchHouseholds(in store: NSPersistentStore? = nil) -> [Household] {
        let req = Household.fetchRequest()
        req.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        if let store { req.affectedStores = [store] }
        return (try? viewContext.fetch(req)) ?? []
    }

    /// Ein geteilter Haushalt (Teilnehmer:in) hat Vorrang vor dem eigenen.
    @discardableResult
    func currentHousehold() -> Household {
        let all = fetchHouseholds()
        if let shared = all.first(where: { isInSharedStore($0) }) { return shared }
        if let own = all.first { return own }

        let h = Household(context: viewContext)
        if let privateStore { viewContext.assign(h, to: privateStore) }
        h.id = UUID()
        h.createdAt = .now
        h.name = "Unsere Watchlist"
        save()
        return h
    }

    func isInSharedStore(_ object: NSManagedObject) -> Bool {
        guard let sharedStore else { return false }
        return object.objectID.persistentStore == sharedStore
    }

    var isParticipant: Bool { isInSharedStore(currentHousehold()) }

    func existingShare(for household: Household) -> CKShare? {
        guard !household.objectID.isTemporaryID else { return nil }
        return (try? container.fetchShares(matching: [household.objectID]))?[household.objectID]
    }

    /// Neue Objekte landen im Store (und damit in der CloudKit-Zone) des Haushalts.
    private func place(_ object: NSManagedObject, nextTo anchor: NSManagedObject) {
        if let store = anchor.objectID.persistentStore {
            viewContext.assign(object, to: store)
        }
    }

    /// Als Besitzer:in müssen neue Objekte explizit in die bestehende Freigabe aufgenommen werden.
    private func addToShareIfNeeded(_ objects: [NSManagedObject], household: Household?) {
        guard let household, !isInSharedStore(household), let share = existingShare(for: household) else { return }
        Task {
            do {
                _ = try await container.share(objects, to: share)
            } catch {
                appLog.error("Objekte konnten nicht zur Freigabe hinzugefügt werden: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Titel und Stimmen

    @discardableResult
    func addTitle(_ draft: TitleDraft, by identity: Identity, decision: Decision = .yes) -> WatchTitle {
        let household = currentHousehold()
        let title = WatchTitle(context: viewContext)
        place(title, nextTo: household)
        title.id = UUID()
        title.addedAt = .now
        title.addedByID = identity.memberID
        title.addedByName = identity.displayName
        draft.apply(to: title)
        title.household = household

        let vote = Vote(context: viewContext)
        place(vote, nextTo: household)
        vote.id = UUID()
        vote.memberID = identity.memberID
        vote.memberName = identity.displayName
        vote.decision = decision.rawValue
        vote.updatedAt = .now
        vote.title = title

        save()
        addToShareIfNeeded([title, vote], household: household)
        return title
    }

    func existingTitle(tmdbID: Int, type: MediaType) -> WatchTitle? {
        guard tmdbID > 0 else { return nil }
        let req = WatchTitle.fetchRequest()
        req.predicate = NSPredicate(format: "tmdbID == %lld AND mediaType == %@", Int64(tmdbID), type.rawValue)
        req.sortDescriptors = [NSSortDescriptor(key: "addedAt", ascending: true)]
        return (try? viewContext.fetch(req))?.first
    }

    /// Abgleich über Name und Art, wenn keine TMDB-ID bekannt ist (z. B. geteilter Titel ohne Treffer).
    private func existingTitle(named draft: TitleDraft) -> WatchTitle? {
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        guard draft.tmdbID == 0, !name.isEmpty else { return nil }
        let req = WatchTitle.fetchRequest()
        req.predicate = NSPredicate(format: "name ==[cd] %@ AND mediaType == %@", name, draft.mediaType.rawValue)
        return (try? viewContext.fetch(req))?.first
    }

    enum AddOutcome { case added, matched, alreadyListed }

    /// Daumen hoch aus Entdecken/Teilen: Hat die andere Person den Titel schon
    /// vorgeschlagen, entsteht direkt ein Match; sonst wird er neu vorgeschlagen.
    @discardableResult
    func addOrMatch(_ draft: TitleDraft, by identity: Identity) -> (AddOutcome, WatchTitle) {
        if let existing = existingTitle(tmdbID: draft.tmdbID, type: draft.mediaType) ?? existingTitle(named: draft) {
            if existing.isArchiveOnly {
                // Bisher nur als „schon gesehen“ abgelegt → wird jetzt ein Vorschlag dieser Person.
                if existing.addedByID != identity.memberID {
                    existing.addedByID = identity.memberID
                    existing.addedByName = identity.displayName
                    existing.addedAt = .now
                }
                setDecision(.yes, on: existing, by: identity)
                return (.added, existing)
            }
            if existing.addedByID != identity.memberID, !existing.isMatched {
                setDecision(.yes, on: existing, by: identity)
                return (.matched, existing)
            }
            return (.alreadyListed, existing)
        }
        return (.added, addTitle(draft, by: identity))
    }

    /// „Schon gesehen“ aus Entdecken oder Teilen: bestehenden Titel markieren
    /// oder nur fürs eigene Archiv anlegen (wird nicht vorgeschlagen).
    @discardableResult
    func markSeen(_ draft: TitleDraft, by identity: Identity) -> WatchTitle {
        if let existing = existingTitle(tmdbID: draft.tmdbID, type: draft.mediaType) ?? existingTitle(named: draft) {
            setDecision(.seen, on: existing, by: identity)
            return existing
        }
        return addTitle(draft, by: identity, decision: .seen)
    }

    /// Haben beide denselben Titel unabhängig (vor dem Sync) hinzugefügt, entstehen
    /// zwei Einträge. Zusammengeführt wird deterministisch auf den älteren; das gilt
    /// als beidseitiger Daumen hoch.
    func mergeDuplicateTitles() {
        let req = WatchTitle.fetchRequest()
        req.predicate = NSPredicate(format: "tmdbID > 0")
        let all = (try? viewContext.fetch(req)) ?? []
        let groups = Dictionary(grouping: all) { $0.tmdbKeyValue ?? "" }
        var newVotes: [(Vote, Household?)] = []

        for (_, group) in groups where group.count > 1 {
            let sorted = group.sorted {
                ($0.addedAt ?? .distantPast, $0.id?.uuidString ?? "") < ($1.addedAt ?? .distantPast, $1.id?.uuidString ?? "")
            }
            let keep = sorted[0]
            for dup in sorted.dropFirst() {
                if let other = dup.addedByID, other != keep.addedByID {
                    let decision = dup.adderVote?.decision ?? Decision.yes.rawValue
                    if let v = keep.vote(of: other) {
                        v.decision = decision
                    } else {
                        let v = Vote(context: viewContext)
                        place(v, nextTo: keep)
                        v.id = UUID()
                        v.memberID = other
                        v.memberName = dup.addedByName
                        v.decision = decision
                        v.updatedAt = .now
                        v.title = keep
                        newVotes.append((v, keep.household))
                    }
                    // Der ältere Eintrag war nur archiviert, der andere ein Vorschlag → Vorschlag übernehmen.
                    if keep.isArchiveOnly, decision == Decision.yes.rawValue {
                        keep.addedByID = other
                        keep.addedByName = dup.addedByName
                    }
                }
                viewContext.delete(dup)
            }
        }

        // Doppelte Stimmen derselben Person (gleichzeitig auf zwei Geräten angelegt) bereinigen.
        for title in all where !title.isDeleted {
            for (_, votes) in Dictionary(grouping: title.voteList, by: { $0.memberID ?? "" }) where votes.count > 1 {
                let ordered = votes.sorted {
                    ($0.decision, $0.stars, $0.id?.uuidString ?? "") > ($1.decision, $1.stars, $1.id?.uuidString ?? "")
                }
                ordered.dropFirst().forEach(viewContext.delete)
            }
        }

        if viewContext.hasChanges {
            save()
            for (vote, household) in newVotes where !vote.isDeleted {
                addToShareIfNeeded([vote], household: household)
            }
        }
    }

    func update(_ title: WatchTitle, with draft: TitleDraft) {
        draft.apply(to: title)
        save()
    }

    func setDecision(_ decision: Decision, on title: WatchTitle, by identity: Identity) {
        withVote(on: title, by: identity) { $0.decision = decision.rawValue }
    }

    func setStars(_ stars: Int16, on title: WatchTitle, by identity: Identity) {
        withVote(on: title, by: identity) { $0.stars = stars }
    }

    private func withVote(on title: WatchTitle, by identity: Identity, change: (Vote) -> Void) {
        var created: Vote?
        let vote: Vote
        if let existing = title.vote(of: identity.memberID) {
            vote = existing
        } else {
            vote = Vote(context: viewContext)
            place(vote, nextTo: title)
            vote.id = UUID()
            vote.memberID = identity.memberID
            vote.title = title
            created = vote
        }
        vote.memberName = identity.displayName
        vote.updatedAt = .now
        change(vote)
        save()
        if let created { addToShareIfNeeded([created], household: title.household) }
    }

    func setWatched(_ watched: Bool, on title: WatchTitle) {
        title.watched = watched
        title.watchedAt = watched ? .now : nil
        save()
    }

    func delete(_ title: WatchTitle) {
        viewContext.delete(title)
        save()
    }

    /// Kleine Änderung am Haushalt, damit eine Übertragung zu iCloud ausgelöst wird.
    func pingHousehold() {
        currentHousehold().syncPing = .now
        save()
    }

    // MARK: - Teilen

    enum SharingError: LocalizedError {
        case notOnServer
        var errorDescription: String? {
            "Die Freigabe konnte noch nicht bei iCloud gespeichert werden. Bitte in einigen Minuten erneut versuchen."
        }
    }

    /// Bestehende Freigabe (Besitzer:in oder Teilnehmer:in), z. B. zur Anzeige der Teilnehmenden.
    func currentShare() -> CKShare? {
        existingShare(for: currentHousehold())
    }

    /// Liefert die bestehende Freigabe oder legt eine neue für den eigenen Haushalt an.
    func shareForPresentation() async throws -> CKShare {
        if let message = SyncMonitor.shared.setupError {
            throw NSError(domain: "Watchlist", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let household = currentHousehold()
        if let share = existingShare(for: household) {
            if share.url != nil { return share }
            // Nur lokal angelegte Freigabe (z. B. nach einem iCloud-Fehler) erneut hochladen.
            guard let store = household.objectID.persistentStore else { throw SharingError.notOnServer }
            let saved = try await container.persistUpdatedShare(share, in: store)
            guard saved.url != nil else { throw SharingError.notOnServer }
            return saved
        }
        guard let privateStore else { throw CocoaError(.persistentStoreOperation) }

        // Alle eigenen Titel an den Haushalt hängen, damit sie mitgeteilt werden.
        let req = WatchTitle.fetchRequest()
        req.affectedStores = [privateStore]
        let titles = (try? viewContext.fetch(req)) ?? []
        for t in titles where t.household != household { t.household = household }
        save()

        let (_, share, _) = try await container.share([household] + titles, to: nil)
        share[CKShare.SystemFieldKey.title] = "Unsere Watchlist" as CKRecordValue
        let saved = try await container.persistUpdatedShare(share, in: privateStore)
        guard saved.url != nil else { throw SharingError.notOnServer }
        return saved
    }

    func accept(_ metadata: CKShare.Metadata) async {
        guard let sharedStore else { return }
        do {
            _ = try await container.acceptShareInvitations(from: [metadata], into: sharedStore)
            appLog.info("Einladung angenommen")
            SyncMonitor.shared.syncNow()
        } catch {
            appLog.error("Einladung konnte nicht angenommen werden: \(error.localizedDescription)")
            SyncMonitor.shared.report(error)
        }
    }

    /// Nach dem Beitritt zur Liste der anderen Person: eigene, bisher private Titel
    /// in den gemeinsamen Haushalt übernehmen.
    func consolidateIntoSharedHousehold() {
        guard let sharedStore, let privateStore,
              let target = fetchHouseholds(in: sharedStore).first
        else { return }

        let req = WatchTitle.fetchRequest()
        req.affectedStores = [privateStore]
        let oldTitles = (try? viewContext.fetch(req)) ?? []

        for old in oldTitles {
            let copy = WatchTitle(context: viewContext)
            viewContext.assign(copy, to: sharedStore)
            copyAttributes(from: old, to: copy)
            copy.household = target
            for oldVote in old.voteList {
                let v = Vote(context: viewContext)
                viewContext.assign(v, to: sharedStore)
                copyAttributes(from: oldVote, to: v)
                v.title = copy
            }
            viewContext.delete(old)
        }
        let privateHouseholds = fetchHouseholds(in: privateStore)
        privateHouseholds.filter { existingShare(for: $0) == nil }.forEach(viewContext.delete)

        if !oldTitles.isEmpty || !privateHouseholds.isEmpty {
            appLog.info("\(oldTitles.count) private Titel in die gemeinsame Liste übernommen")
        }
        save()
    }

    private func copyAttributes(from source: NSManagedObject, to target: NSManagedObject) {
        for name in source.entity.attributesByName.keys {
            target.setValue(source.value(forKey: name), forKey: name)
        }
    }
}
