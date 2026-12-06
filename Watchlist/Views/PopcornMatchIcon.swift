import SwiftUI

/// Match-Symbol: eine Popcorntüte, in die zwei Hände gleichzeitig hineingreifen.
/// Die Animation dauert etwa zwei Sekunden (Hände greifen hinein, Popcorn hüpft).
/// Mit `animated: false` wird direkt das Endbild gezeigt (z. B. für das App-Icon).
struct PopcornMatchIcon: View {
    var size: CGFloat = 46
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reach: Bool
    @State private var hop = false

    init(size: CGFloat = 46, animated: Bool = true) {
        self.size = size
        self.animated = animated
        _reach = State(initialValue: !animated)
    }

    private let popcorn = Color(red: 1.0, green: 0.95, blue: 0.80)
    private let popcornEdge = Color(red: 0.86, green: 0.74, blue: 0.48)
    // Zwei helle Hauttöne, leicht unterschiedlich, damit die Hände unterscheidbar bleiben.
    private let handA = Color(red: 0.98, green: 0.84, blue: 0.72)
    private let handB = Color(red: 0.91, green: 0.72, blue: 0.58)

    var body: some View {
        let s = size
        ZStack {
            kernels(back: true)
            hand(color: handA, leading: true)
            hand(color: handB, leading: false)
            kernels(back: false)
            Bucket()
                .frame(width: s * 0.64, height: s * 0.48)
                .offset(y: s * 0.24)
        }
        .frame(width: s, height: s)
        .accessibilityHidden(true)
        .onAppear(perform: start)
    }

    private func start() {
        guard animated, !reduceMotion else {
            reach = true
            return
        }
        withAnimation(.easeOut(duration: 1.1)) { reach = true }
        withAnimation(.easeOut(duration: 0.36).delay(1.1)) { hop = true }
        withAnimation(.easeIn(duration: 0.5).delay(1.5)) { hop = false }
    }

    private func hand(color: Color, leading: Bool) -> some View {
        let s = size
        let sign: CGFloat = leading ? -1 : 1
        return Image(systemName: "hand.raised.fill")
            .resizable()
            .scaledToFit()
            .frame(width: s * 0.30)
            .foregroundStyle(color)
            .scaleEffect(x: leading ? 1 : -1)
            .rotationEffect(.degrees(leading ? 150 : -150))
            .offset(
                x: sign * (reach ? s * 0.14 : s * 0.62),
                y: reach ? -s * 0.17 : -s * 0.62
            )
            .opacity(reach ? 1 : 0)
    }

    /// Popcorn-Kuppel über dem Tütenrand, geteilt in hintere und vordere Lage,
    /// damit die Fingerspitzen zwischen den Körnern verschwinden.
    private func kernels(back: Bool) -> some View {
        let s = size
        let positions: [(x: CGFloat, y: CGFloat, r: CGFloat, back: Bool)] = [
            (-0.20, -0.04, 0.12, true), (0.0, -0.10, 0.13, true), (0.20, -0.04, 0.12, true),
            (-0.10, -0.12, 0.10, true), (0.11, -0.13, 0.10, true),
            (-0.24, 0.03, 0.11, false), (-0.08, 0.01, 0.12, false), (0.08, 0.0, 0.12, false), (0.24, 0.03, 0.11, false),
        ]
        return ZStack {
            ForEach(Array(positions.enumerated()).filter { $0.element.back == back }, id: \.offset) { index, k in
                Circle()
                    .fill(popcorn)
                    .overlay(Circle().strokeBorder(popcornEdge, lineWidth: max(0.5, s * 0.012)))
                    .frame(width: s * k.r * 2, height: s * k.r * 2)
                    .offset(x: s * k.x, y: s * k.y + (hop ? -s * (index.isMultiple(of: 2) ? 0.07 : 0.045) : 0))
            }
        }
        .offset(y: s * 0.0)
    }
}

/// Gestreifte, nach unten schmaler werdende Tüte mit Rand.
private struct Bucket: View {
    private let red = Color(red: 0.72, green: 0.20, blue: 0.19)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .top) {
                HStack(spacing: 0) {
                    ForEach(0..<5) { i in
                        Rectangle().fill(i.isMultiple(of: 2) ? red : .white)
                    }
                }
                .clipShape(Trapezoid(bottomInset: 0.14))
                Trapezoid(bottomInset: 0.14)
                    .stroke(red.opacity(0.9), lineWidth: max(0.5, w * 0.02))
                RoundedRectangle(cornerRadius: h * 0.05)
                    .fill(red)
                    .frame(width: w * 1.04, height: h * 0.12)
                    .offset(y: -h * 0.04)
            }
            .frame(width: w, height: h)
        }
    }
}

private struct Trapezoid: Shape {
    var bottomInset: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset = rect.width * bottomInset
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + inset, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

#Preview {
    VStack(spacing: 40) {
        PopcornMatchIcon(size: 46)
        PopcornMatchIcon(size: 160)
    }
}
