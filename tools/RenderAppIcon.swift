import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct IconView: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.30, green: 0.40, blue: 0.56),
                                    Color(red: 0.13, green: 0.18, blue: 0.29)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.white.opacity(0.18), .clear],
                           center: .init(x: 0.5, y: 0.55), startRadius: 20, endRadius: 520)
            PopcornMatchIcon(size: 760, animated: false)
                .offset(y: -48) // Motiv (Hände bis Tütenboden) optisch mittig
                .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
        }
        .frame(width: 1024, height: 1024)
    }
}

@MainActor func render(to path: String) {
    let renderer = ImageRenderer(content: IconView())
    renderer.scale = 1
    guard let cg = renderer.cgImage else { fatalError("Rendern fehlgeschlagen") }
    // Ohne Alphakanal neu zeichnen (App-Icons dürfen keine Transparenz haben).
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    let opaque = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, opaque, nil)
    CGImageDestinationFinalize(dest)
}

@main struct Main {
    @MainActor static func main() { render(to: CommandLine.arguments[1]) }
}
