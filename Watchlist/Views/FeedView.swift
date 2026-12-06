import CoreData
import SwiftUI

/// Neue Titel der anderen Person: Daumen hoch (Match → gemeinsame Liste) oder
/// Daumen runter (bleibt auf deren Einzelliste).
struct FeedView: View {
    @EnvironmentObject private var identity: Identity
    @FetchRequest(sortDescriptors: [SortDescriptor(\WatchTitle.addedAt)], animation: .default)
    private var titles: FetchedResults<WatchTitle>
    /// Stimmen ändern nur die Beziehung, nicht den Titel selbst; dieser Fetch sorgt für Aktualisierung.
    @FetchRequest(sortDescriptors: []) private var votes: FetchedResults<Vote>

    @State private var match: MatchEvent?
    @State private var detail: WatchTitle?
    @State private var showSettings = false

    private var queue: [WatchTitle] {
        _ = votes.count
        return titles.filter { $0.needsDecision(by: identity.memberID) }
    }

    private var partner: String { Partner.name(from: titles, me: identity.memberID) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let current = queue.first {
                    VStack(spacing: 16) {
                        InfoCard(info: CardInfo(title: current)) {
                            HStack {
                                Label("Vorschlag von \(current.addedByName ?? partner)", systemImage: "person.crop.circle")
                                Spacer()
                                Text("Details").foregroundStyle(.tint)
                            }
                        }
                        .id(current.objectID)
                        .transition(.opacity)
                        .onTapGesture { detail = current }

                        ThumbsBar(onNo: { decide(.no, on: current) },
                                  onYes: { decide(.yes, on: current) },
                                  onSeen: { decide(.seen, on: current) })

                        Text(queue.count == 1 ? "Ein Vorschlag offen" : "\(queue.count) Vorschläge offen")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                } else {
                    ContentUnavailableView(
                        "Alles gesichtet",
                        systemImage: "tray",
                        description: Text("Neue Vorschläge von \(partner) erscheinen hier. Unter „Entdecken“ gibt es aktuelle Titel eurer Dienste.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.25), value: queue.first?.objectID)
            .navigationTitle("Vorschläge")
            .toolbar {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Einstellungen")
            }
            .sheet(item: $detail) { t in
                NavigationStack { TitleDetailView(title: t) }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .matchBanner($match)
        }
    }

    private func decide(_ decision: Decision, on title: WatchTitle) {
        PersistenceController.shared.setDecision(decision, on: title, by: identity)
        guard decision == .yes || decision == .seen else { return }
        withAnimation(.easeOut) {
            match = MatchEvent(name: title.displayName, kind: decision == .yes ? .match : .seen) {
                PersistenceController.shared.setDecision(.undecided, on: title, by: identity)
            }
        }
    }
}
