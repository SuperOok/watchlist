import CoreImage
import SwiftUI
import UIKit

/// Farbschema „Kinosaal“: Nachtblau als Grundton, Popcorn-Creme als warme Fläche,
/// Kinorot sparsam als Akzent (Match, „Will ich sehen“, Zähler).
enum Theme {
    /// Grund der Ansichten: helles Creme bzw. tiefes Nachtblau.
    static let background = dynamic(light: (0.965, 0.945, 0.914), dark: (0.055, 0.078, 0.133))
    /// Karten und Listenzeilen.
    static let card = dynamic(light: (1.0, 0.988, 0.968), dark: (0.094, 0.129, 0.204))
    /// Kleine Flächen wie Dienst-Plaketten.
    static let chip = dynamic(light: (0.925, 0.890, 0.824), dark: (0.153, 0.204, 0.302))
    /// Nachtblau des App-Icons.
    static let night = Color(red: 0.13, green: 0.18, blue: 0.29)
    static let nightLight = Color(red: 0.30, green: 0.40, blue: 0.56)
    /// Warme Creme der Popcornkörner.
    static let cream = Color(red: 1.0, green: 0.95, blue: 0.80)
    /// Kinorot – nur für wenige, wichtige Stellen.
    static let red = dynamic(light: (0.72, 0.20, 0.19), dark: (0.88, 0.36, 0.33))

    /// Warmes Bernstein für die Vorfreude-Flammen (getrennt vom Kinorot des Popcorns).
    static let amber = dynamic(light: (0.85, 0.45, 0.08), dark: (0.98, 0.62, 0.22))

    static let nightGradient = LinearGradient(colors: [nightLight, night], startPoint: .top, endPoint: .bottom)

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

extension View {
    /// Listen und Formulare auf den Theme-Hintergrund setzen.
    func themedListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
    }
}

/// Ermittelt die Durchschnittsfarbe eines Posters (für die Tönung der Karten).
enum PosterPalette {
    @MainActor private static var cache: [URL: Color] = [:]
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    @MainActor
    static func color(for url: URL?) async -> Color? {
        guard let url else { return nil }
        if let cached = cache[url] { return cached }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        let rgb = await Task.detached(priority: .utility) { averageRGB(of: data) }.value
        guard let rgb else { return nil }
        let color = Color(red: rgb.0, green: rgb.1, blue: rgb.2)
        cache[url] = color
        return color
    }

    private static func averageRGB(of data: Data) -> (Double, Double, Double)? {
        guard let image = CIImage(data: data),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [
                  kCIInputImageKey: image,
                  kCIInputExtentKey: CIVector(cgRect: image.extent),
              ]),
              let output = filter.outputImage
        else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }
}
