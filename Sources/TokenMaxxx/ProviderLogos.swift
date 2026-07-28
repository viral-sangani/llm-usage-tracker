import SwiftUI
import AppKit

/// Official provider marks, bundled as PNGs from lobe-icons.
///
/// Several marks (OpenAI, Kimi, Grok) are monochrome and ship in two variants:
/// a black version for light backgrounds and a white one for dark. Loading the
/// wrong variant makes the logo invisible, so the correct one is chosen from the
/// active colour scheme at render time.
@MainActor
enum ProviderLogoImage {
    /// Decoded images are reused across rows; only touched during view rendering.
    private static var cache: [String: NSImage] = [:]

    /// Bundled logo for `provider`, or nil if the asset is missing.
    static func image(for provider: Provider, dark: Bool) -> NSImage? {
        let key = "\(dark ? "dark" : "light")/\(provider.logoAssetName)"
        if let cached = cache[key] { return cached }
        guard let url = Bundle.module.url(
            forResource: provider.logoAssetName,
            withExtension: "png",
            subdirectory: "Logos/\(dark ? "dark" : "light")"
        ), let image = NSImage(contentsOf: url) else {
            return nil
        }
        cache[key] = image
        return image
    }
}

extension Provider {
    /// Filename of this provider's logo asset, sans extension.
    var logoAssetName: String {
        switch self {
        case .claude: "claude"
        case .codex: "openai"
        case .gemini: "gemini"
        case .kimi: "kimi"
        case .grok: "grok"
        }
    }

    /// Some marks are only supplied as a white glyph meant to sit on the brand's
    /// own colour (Kimi). On a light tile those vanish, so such providers get
    /// their brand colour as the tile fill instead of the neutral default.
    func logoTileFill(dark: Bool) -> Color? {
        switch self {
        case .kimi: dark ? nil : Color(red: 0.09, green: 0.47, blue: 1.0)
        default: nil
        }
    }
}

/// Renders a provider's bundled mark, falling back to a tinted monogram if the
/// asset can't be loaded so a row never appears to be missing its icon.
struct ProviderLogoView: View {
    let provider: Provider
    let side: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let image = ProviderLogoImage.image(for: provider, dark: colorScheme == .dark) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
        } else {
            Text(provider.name.prefix(1))
                .font(.system(size: side * 0.6, weight: .bold, design: .rounded))
                .foregroundStyle(provider.tint)
                .frame(width: side, height: side)
        }
    }
}
