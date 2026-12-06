import SwiftUI

/// Ladeanzeige: eine sich drehende Filmrolle (Scheibe mit fünf ausgestanzten Löchern).
struct FilmReelSpinner: View {
    var size: CGFloat = 24

    @State private var spinning = false

    var body: some View {
        ZStack {
            Circle()
            ForEach(0..<5, id: \.self) { i in
                Circle()
                    .frame(width: size * 0.24, height: size * 0.24)
                    .offset(y: -size * 0.26)
                    .rotationEffect(.degrees(Double(i) * 72))
                    .blendMode(.destinationOut)
            }
            Circle()
                .frame(width: size * 0.12, height: size * 0.12)
                .blendMode(.destinationOut)
        }
        .compositingGroup()
        .foregroundStyle(.tint)
        .frame(width: size, height: size)
        .rotationEffect(.degrees(spinning ? 360 : 0))
        .animation(.linear(duration: 1.4).repeatForever(autoreverses: false), value: spinning)
        .onAppear { spinning = true }
        .accessibilityLabel("Lädt")
    }
}

/// Filmrolle mit kurzem Text darunter, für ganze Bereiche.
struct FilmReelLoading: View {
    var text: String = "Lädt …"

    var body: some View {
        VStack(spacing: 14) {
            FilmReelSpinner(size: 52)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
