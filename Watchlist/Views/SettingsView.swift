import CoreData
import CloudKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var identity: Identity
    @AppStorage(MetadataService.tmdbKeyDefaultsKey, store: AppGroup.defaults) private var tmdbKey = ""
    @AppStorage(MetadataService.omdbKeyDefaultsKey, store: AppGroup.defaults) private var omdbKey = ""
    @AppStorage(Providers.subscriptionsKey, store: AppGroup.defaults)
    private var subscriptionsRaw = Providers.defaultSubscriptions.joined(separator: ",")
    @Environment(\.dismiss) private var dismiss
    @FetchRequest(sortDescriptors: []) private var households: FetchedResults<Household>
    @FetchRequest(sortDescriptors: []) private var titles: FetchedResults<WatchTitle>

    private var partnerName: String? {
        let name = Partner.name(from: titles, me: identity.memberID)
        return name == "Partner:in" ? nil : name
    }

    /// Namen aus den eigenen Einträgen, nach iCloud-Benutzerkennung.
    private var knownNames: [String: String] {
        var names: [String: String] = [:]
        for t in titles {
            if let id = t.addedByID, let n = t.addedByName, !n.isEmpty { names[id] = n }
            for v in t.voteList {
                if let id = v.memberID, let n = v.memberName, !n.isEmpty { names[id] = n }
            }
        }
        return names
    }

    @State private var sharingError: String?
    @State private var presentingShare = false
    @State private var share: CKShare?
    @ObservedObject private var monitor = SyncMonitor.shared

    private var persistence: PersistenceController { .shared }

    var body: some View {
        NavigationStack {
            Form {
                Section("Profil") {
                    TextField("Dein Name", text: $identity.displayName)
                }
                .listRowBackground(Theme.card)

                Section {
                    SyncStatusRow(monitor: monitor, isShared: share != nil)
                    if let share {
                        ForEach(share.participants, id: \.self) { participant in
                            ParticipantRow(participant: participant,
                                           isMe: participant == share.currentUserParticipant,
                                           myName: identity.displayName,
                                           knownNames: knownNames,
                                           partnerName: partnerName)
                        }
                    }
                    Button {
                        monitor.syncNow()
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            share = persistence.currentShare()
                        }
                    } label: {
                        Label("Jetzt abgleichen", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(monitor.isSyncing)
                    Button {
                        Task { await presentSharing() }
                    } label: {
                        if presentingShare {
                            FilmReelSpinner(size: 22)
                        } else {
                            Label(shareButtonTitle, systemImage: "person.2.badge.plus")
                        }
                    }
                    .disabled(presentingShare)
                } header: {
                    Text("iCloud-Abgleich")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let error = sharingError ?? monitor.setupError ?? monitor.lastError {
                            Text(error).foregroundStyle(.red)
                        }
                        Text(shareFooter)
                    }
                }
                .listRowBackground(Theme.card)

                Section {
                    ForEach(Providers.streaming, id: \.self) { provider in
                        Button {
                            toggle(provider)
                        } label: {
                            HStack {
                                Text(provider).foregroundStyle(.primary)
                                Spacer()
                                if subscriptions.contains(provider) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                } header: {
                    Text("Meine Streaming-Dienste")
                } footer: {
                    Text("„Entdecken“ zeigt nur Titel, die auf diesen Diensten im Abo oder kostenlos verfügbar sind. Die Auswahl gilt für dieses Gerät.")
                }
                .listRowBackground(Theme.card)

                Section {
                    SecureField("TMDB API-Key oder Read Access Token", text: $tmdbKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("Kostenlosen TMDB-Key anlegen", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                    SecureField("OMDb API-Key", text: $omdbKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("Kostenlosen OMDb-Key anlegen", destination: URL(string: "https://www.omdbapi.com/apikey.aspx")!)
                } header: {
                    Text("Titel-Infos")
                } footer: {
                    Text("TMDB liefert Suche, Poster, Genres, Länge, Trailer und die Streaming-Dienste in Deutschland (Daten von JustWatch). OMDb ergänzt IMDb- und Rotten-Tomatoes-Bewertungen. Die Keys bleiben auf diesem Gerät.")
                }
                .listRowBackground(Theme.card)
            }
            .themedListBackground()
            .navigationTitle("Einstellungen")
            .task { share = persistence.currentShare() }
            .onChange(of: monitor.lastImport) { share = persistence.currentShare() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }

    private var subscriptions: [String] { splitList(subscriptionsRaw) }

    private func toggle(_ provider: String) {
        var list = subscriptions
        if let i = list.firstIndex(of: provider) { list.remove(at: i) } else { list.append(provider) }
        subscriptionsRaw = list.joined(separator: ",")
    }

    private var isParticipant: Bool {
        households.contains { persistence.isInSharedStore($0) }
    }

    private var shareButtonTitle: String {
        if isParticipant { return "Freigabe anzeigen" }
        if share?.url != nil { return "Freigabe verwalten" }
        return "Partner:in einladen"
    }

    private var shareFooter: String {
        isParticipant
            ? "Diese Liste wird mit dir geteilt. Der Abgleich läuft automatisch beim Öffnen der App und wenn die andere Person etwas ändert."
            : "Die Einladung wird per Link verschickt. Nach dem Annehmen gleichen beide Geräte automatisch ab – beim Öffnen der App und bei Änderungen. Beide brauchen Internet und ein iCloud-Konto."
    }

    private func presentSharing() async {
        presentingShare = true
        defer { presentingShare = false }
        sharingError = nil
        guard FileManager.default.ubiquityIdentityToken != nil else {
            sharingError = "Zum Teilen muss das Gerät bei iCloud angemeldet sein."
            return
        }
        do {
            try await SharingPresenter.shared.present()
            share = persistence.currentShare()
        } catch {
            sharingError = SyncMonitor.describe(error)
        }
    }
}

private struct SyncStatusRow: View {
    @ObservedObject var monitor: SyncMonitor
    let isShared: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(monitor.isHealthy ? AnyShapeStyle(.tint) : AnyShapeStyle(.red))
                .symbolEffect(.pulse, isActive: monitor.isSyncing)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(subtitle(now: context.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        if !monitor.isHealthy { return "exclamationmark.icloud" }
        if monitor.isSyncing { return "arrow.triangle.2.circlepath.icloud" }
        return "icloud"
    }

    private var title: String {
        if monitor.setupError != nil { return "iCloud nicht verbunden" }
        if monitor.lastError != nil { return "Abgleich gestört" }
        return isShared ? "Verbunden über iCloud" : "iCloud aktiv – noch nicht geteilt"
    }

    private func subtitle(now: Date) -> String {
        if monitor.isSyncing { return "Gleicht gerade ab …" }
        guard let last = monitor.lastSync else { return "Noch kein Abgleich" }
        if now.timeIntervalSince(last) < 60 { return "Zuletzt abgeglichen: gerade eben" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "de_DE")
        return "Zuletzt abgeglichen: \(f.localizedString(for: last, relativeTo: now))"
    }
}

private struct ParticipantRow: View {
    let participant: CKShare.Participant
    let isMe: Bool
    let myName: String
    let knownNames: [String: String]
    /// Name der anderen Person aus den App-Einträgen (bei zwei Personen eindeutig).
    let partnerName: String?

    var body: some View {
        HStack {
            Image(systemName: participant.role == .owner ? "person.crop.circle.fill" : "person.crop.circle")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(status).font(.caption).foregroundStyle(statusColor)
            }
        }
    }

    private var name: String {
        // iCloud liefert für die eigene Person meist keinen Namen mit.
        if isMe { return myName.isEmpty ? "Du" : "\(myName) (du)" }
        let identity = participant.userIdentity
        // Name aus der App (z. B. „Joanna“), zugeordnet über die iCloud-Benutzerkennung.
        if let id = identity.userRecordID?.recordName, let known = knownNames[id] {
            return known
        }
        if let partnerName { return partnerName }
        if let components = identity.nameComponents {
            let formatted = PersonNameComponentsFormatter().string(from: components)
            if !formatted.isEmpty { return formatted }
        }
        return identity.lookupInfo?.emailAddress ?? identity.lookupInfo?.phoneNumber ?? "Unbekannt"
    }

    private var status: String {
        if participant.role == .owner { return "Eigentümer:in der Liste" }
        switch participant.acceptanceStatus {
        case .accepted: return "Verbunden"
        case .pending: return "Eingeladen – noch nicht angenommen"
        case .removed: return "Entfernt"
        default: return "Unbekannt"
        }
    }

    private var statusColor: Color {
        participant.role != .owner && participant.acceptanceStatus == .pending ? .orange : .secondary
    }
}
