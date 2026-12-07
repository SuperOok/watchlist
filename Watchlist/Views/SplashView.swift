import SwiftUI

/// Startanimation: Auf Nachtblau erscheint „Watchlist“ über der Popcorn-Animation,
/// dann dreht sich das W um 540° um die waagerechte Achse und wird zum M – „Matchlist“.
struct SplashView: View {
    var onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false
    @State private var showTitle = false
    @State private var flip = 0.0
    @State private var showIcon = false

    var body: some View {
        ZStack {
            // Außen exakt das Nachtblau des System-Startbildschirms, damit kein Sprung entsteht.
            Theme.night.ignoresSafeArea()
            RadialGradient(colors: [Theme.nightLight, Theme.night], center: .center, startRadius: 0, endRadius: 420)
                .ignoresSafeArea()
                .opacity(glow ? 1 : 0)

            VStack(spacing: 28) {
                HStack(spacing: 0) {
                    FlipLetter(angle: flip)
                    Text("atchlist")
                }
                .font(.system(size: 52, weight: .semibold, design: .serif))
                .foregroundStyle(Theme.cream)
                .opacity(showTitle ? 1 : 0)
                .offset(y: showTitle ? 0 : 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Matchlist")

                if showIcon {
                    PopcornMatchIcon(size: 170)
                } else {
                    Color.clear.frame(width: 170, height: 170)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onFinished)
        .task { await run() }
    }

    private func run() async {
        if reduceMotion {
            glow = true; showTitle = true; showIcon = true; flip = 540
            try? await Task.sleep(for: .seconds(1.2))
            onFinished()
            return
        }
        withAnimation(.easeOut(duration: 0.6)) { glow = true }
        withAnimation(.easeOut(duration: 0.5).delay(0.15)) { showTitle = true }
        showIcon = true // Hände greifen 1,1 s lang in die Tüte, dann hüpft das Popcorn.
        try? await Task.sleep(for: .seconds(0.8))
        withAnimation(.easeInOut(duration: 1.2)) { flip = 540 }
        try? await Task.sleep(for: .seconds(1.8))
        onFinished()
    }
}

/// Buchstabe, der sich um die waagerechte Achse dreht: Vorderseite „W“, Rückseite „M“.
/// Nach 540° liegt die Rückseite vorn – das M steht aufrecht.
private struct FlipLetter: View, Animatable {
    var angle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let backVisible = cos(angle * .pi / 180) < 0
        ZStack {
            // Beide Buchstaben unsichtbar für eine feste Breite, damit „atchlist“ nicht springt.
            Text("W").hidden()
            Text("M").hidden()
            Text(backVisible ? "M" : "W")
                // Rückseite vorab spiegeln, damit sie nach der halben Drehung richtig herum steht.
                .scaleEffect(y: backVisible ? -1 : 1)
                .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        }
    }
}
