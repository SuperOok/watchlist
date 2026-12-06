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

    @State private var sharingError: String?
    @State private var presentingShare = false

    private var persistence: PersistenceController { .shared }

    var body: some View {
        NavigationStack {
            Form {
                Section("Profil") {
                    TextField("Dein Name", text: $identity.displayName)
                }

                Section {
                    Button {
                        Task { await presentSharing() }
                    } label: {
                        if presentingShare {
                            ProgressView()
                        } else {
                            Label(shareButtonTitle, systemImage: "person.2.badge.plus")
                        }
                    }
                    .disabled(presentingShare)
                } header: {
                    Text("Gemeinsame Liste")
                } footer: {
                    Text(sharingError ?? shareFooter)
                        .foregroundStyle(sharingError == nil ? Color.secondary : Color.red)
                }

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
            }
            .navigationTitle("Einstellungen")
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
        if let h = households.first, persistence.existingShare(for: h) != nil { return "Freigabe verwalten" }
        return "Partner:in einladen"
    }

    private var shareFooter: String {
        isParticipant
            ? "Diese Liste wird mit dir geteilt. Änderungen erscheinen auf beiden Geräten."
            : "Die Einladung wird per Nachricht verschickt. Nach dem Öffnen des Links sehen beide dieselbe Liste."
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
        } catch {
            sharingError = error.localizedDescription
        }
    }
}
