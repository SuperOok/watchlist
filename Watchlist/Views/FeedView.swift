import CoreData
import SwiftUI

/// Vorschläge der anderen Person (Bereich in „Entdecken“): Daumen hoch → Match,
/// Daumen runter → Archiv „Abgelehnt“, „Schon gesehen“ → Archiv „Gesehen“.
struct ProposalsView: View {
    let kind: DiscoverKind
    let excludedGenres: Set<String>
    @Binding var match: MatchEvent?
    var onEmptyAction: (() -> Void)?

    @EnvironmentObject private var identity: Identity
    @FetchRequest(sortDescriptors: [SortDescriptor(\WatchTitle.addedAt)], animation: .default)
    private var titles: FetchedResults<WatchTitle>
    /// Stimmen ändern nur die Beziehung, nicht den Titel selbst; dieser Fetch sorgt für Aktualisierung.
    @FetchRequest(sortDescriptors: []) private var votes: FetchedResults<Vote>

    @State private var detail: WatchTitle?
    /// Übersprungene Vorschläge (in dieser Sitzung) wandern ans Ende der Reihe.
    @State private var skipped: [NSManagedObjectID] = []

    static func pending<S: Sequence>(_ titles: S, me: String, kind: DiscoverKind = .all,
                                     excludedGenres: Set<String> = []) -> [WatchTitle]
    where S.Element == WatchTitle {
        titles.filter { title in
            guard title.needsDecision(by: me), kind.types.contains(title.kind) else { return false }
            return excludedGenres.isDisjoint(with: title.genreList)
        }
    }

    private var queue: [WatchTitle] {
        _ = votes.count
        let pending = Self.pending(titles, me: identity.memberID, kind: kind, excludedGenres: excludedGenres)
        let later = Set(skipped)
        return pending.filter { !later.contains($0.objectID) }
            + skipped.compactMap { id in pending.first { $0.objectID == id } }
    }

    private var partner: String { Partner.name(from: titles, me: identity.memberID) }

    var body: some View {
        VStack(spacing: 0) {
            if let current = queue.first {
                VStack(spacing: 16) {
                    InfoCard(info: CardInfo(title: current))
                    .id(current.objectID)
                    .transition(.opacity)
                    .onTapGesture { detail = current }

                    ThumbsBar(onNo: { decide(.no, on: current) },
                              onYes: { decide(.yes, on: current) },
                              onSeen: { decide(.seen, on: current) },
                              onSkip: queue.count > 1 ? { skip(current) } : nil)
                }
                .padding([.horizontal, .bottom])
            } else {
                ContentUnavailableView {
                    Label("Keine offenen Vorschläge", systemImage: "tray")
                } description: {
                    Text(excludedGenres.isEmpty && kind == .all
                         ? "Neue Vorschläge von \(partner) erscheinen hier."
                         : "Für diesen Filter gibt es keine offenen Vorschläge von \(partner).")
                } actions: {
                    if let onEmptyAction {
                        Button("Auf euren Diensten stöbern", action: onEmptyAction)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.25), value: queue.first?.objectID)
        .sheet(item: $detail) { t in
            NavigationStack { TitleDetailView(title: t) }
        }
    }

    private func skip(_ title: WatchTitle) {
        skipped.removeAll { $0 == title.objectID }
        skipped.append(title.objectID)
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
