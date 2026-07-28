import SwiftUI

enum GaugeTheme {
    static let panel = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let hairline = Color.primary.opacity(0.075)
    static let secondaryText = Color.secondary.opacity(0.86)
    /// Tile behind a provider logo — a soft lift off the panel, not a coloured chip.
    static let logoTile = Color.primary.opacity(0.07)
    /// Unfilled portion of a meter track.
    static let track = Color.primary.opacity(0.12)
}

struct ProviderBadge: View {
    let provider: Provider
    var size: CGFloat = 32
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(provider.logoTileFill(dark: colorScheme == .dark) ?? GaugeTheme.logoTile)
            .overlay {
                ProviderLogoView(provider: provider, side: size * 0.58)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                    .stroke(GaugeTheme.hairline)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct MeterBar: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(GaugeTheme.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(5, proxy.size.width * min(max(progress, 0), 1)))
            }
        }
        .frame(height: 5)
        .accessibilityValue("\(Int(progress * 100)) percent used")
    }
}

struct RingMeter: View {
    let progress: Double
    let tint: Color
    var size: CGFloat = 74

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 7))
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(progress * 100))%")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Overall usage")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}
