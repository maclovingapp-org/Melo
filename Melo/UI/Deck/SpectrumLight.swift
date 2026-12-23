import SwiftUI

/// The display's backlight: layers of blurred blue-white light that swell with the music.
/// They sink to a low glow along the bottom when playback stops. Under Reduce Motion they stay still.
struct SpectrumLight: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let levels = reduceMotion ? SpectrumAnalyzer.silence : store.spectrum
        LightLayers(levels: BandLevels(values: levels))
            .animation(store.isPlaying ? nil : .easeOut(duration: 0.7), value: levels)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct LightLayers: View, Animatable {
    nonisolated var levels: BandLevels

    nonisolated var animatableData: BandLevels {
        get { levels }
        set { levels = newValue }
    }

    /// Back to front: each layer is lower, sharper and brighter than the one behind it.
    /// The front one stays below the text so the artist and time remain readable.
    private static let layers: [(height: CGFloat, blur: CGFloat, light: Double, spread: Int, mirrored: Bool)] = [
        (1.00, 11, 0.15, 2, false),
        (0.80, 8, 0.14, 2, true),
        (0.10, 3.5, 0.50, 1, false)
    ]

    var body: some View {
        Canvas { context, size in
            let energy = Double(levels.values.reduce(0, +)) / Double(levels.values.count)
            for layer in Self.layers {
                let light = layer.light * (0.80 + 0.40 * energy)
                let values = levels.smoothed(over: layer.spread)
                let crest = Self.crest(layer.mirrored ? values.reversed() : values, height: layer.height, in: size)
                context.drawLayer { glow in
                    glow.addFilter(.blur(radius: layer.blur))
                    glow.fill(crest, with: .linearGradient(
                        Gradient(colors: [MeloTheme.displayLight.opacity(0.7 * light), MeloTheme.displayLight.opacity(light)]),
                        startPoint: CGPoint(x: 0, y: size.height * (1 - layer.height)), endPoint: CGPoint(x: 0, y: size.height)
                    ))
                }
            }
        }
    }

    /// A smooth hill line through the levels, closed well outside the display so the blur has no visible edge.
    private static func crest(_ values: [Float], height: CGFloat, in size: CGSize) -> Path {
        let margin: CGFloat = 40, resting: CGFloat = 5
        let step = size.width / CGFloat(values.count - 1)
        let points = values.enumerated().map { index, value in
            let level = max(0, min(1, CGFloat(value)))
            return CGPoint(x: CGFloat(index) * step, y: size.height - resting - level * (size.height * height - resting))
        }
        var path = Path()
        path.move(to: CGPoint(x: -margin, y: size.height + margin))
        path.addLine(to: CGPoint(x: -margin, y: points[0].y))
        path.addLine(to: points[0])
        for (a, b) in zip(points, points.dropFirst()) {
            let middle = (a.x + b.x) / 2
            path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
        }
        path.addLine(to: CGPoint(x: size.width + margin, y: points[points.count - 1].y))
        path.addLine(to: CGPoint(x: size.width + margin, y: size.height + margin))
        path.closeSubpath()
        return path
    }
}

/// Lets SwiftUI animate all columns at once.
struct BandLevels: VectorArithmetic, Sendable {
    var values: [Float]

    static let zero = BandLevels(values: SpectrumAnalyzer.silence)

    static func + (a: Self, b: Self) -> Self { Self(values: zip(a.values, b.values).map(+)) }
    static func - (a: Self, b: Self) -> Self { Self(values: zip(a.values, b.values).map(-)) }

    mutating func scale(by rhs: Double) {
        for i in values.indices { values[i] *= Float(rhs) }
    }

    /// Averages each band with its neighbours so the light rolls, then deepens the hills and valleys.
    func smoothed(over spread: Int) -> [Float] {
        let average = values.reduce(0, +) / Float(values.count)
        return values.indices.map { index in
            let near = values[max(0, index - spread)...min(values.count - 1, index + spread)]
            let level = near.reduce(0, +) / Float(near.count)
            return level + 0.9 * (level - average)
        }
    }

    var magnitudeSquared: Double { values.reduce(0) { $0 + Double($1 * $1) } }
}
