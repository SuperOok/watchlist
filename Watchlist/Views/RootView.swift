import CoreData
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var identity: Identity
    @FetchRequest(sortDescriptors: [SortDescriptor(\WatchTitle.addedAt, order: .reverse)])
    private var titles: FetchedResults<WatchTitle>

    @FetchRequest(sortDescriptors: []) private var votes: FetchedResults<Vote>

    private var feedCount: Int {
        _ = votes.count
        return titles.filter { $0.needsDecision(by: identity.memberID) }.count
    }

    var body: some View {
        if !identity.isReady {
            ProgressView("Verbinde mit iCloud …")
        } else if identity.displayName.isEmpty {
            OnboardingView()
        } else {
            TabView {
                FeedView()
                    .tabItem { Label("Vorschläge", systemImage: "tray.full") }
                    .badge(feedCount)
                DiscoverView()
                    .tabItem { Label("Entdecken", systemImage: "safari") }
                TitleListView(kind: .shared)
                    .tabItem { Label("Gemeinsam", systemImage: "person.2") }
                TitleListView(kind: .personal)
                    .tabItem { Label("Einzeln", systemImage: "person") }
                TitleListView(kind: .watched)
                    .tabItem { Label("Gesehen", systemImage: "checkmark.circle") }
            }
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject private var identity: Identity
    @State private var name = ""

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "film.stack")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Eure Watchlist").font(.largeTitle.weight(.semibold)).fontDesign(.serif)
            Text("Titel sammeln, gegenseitig vorschlagen und bei einem Match gemeinsam schauen.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            TextField("Dein Vorname", text: $name)
                .textFieldStyle(.roundedBorder)
                .textContentType(.givenName)
                .submitLabel(.done)
                .onSubmit(save)
            Button("Los geht's", action: save)
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
        }
        .padding(32)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        identity.displayName = trimmed
    }
}
