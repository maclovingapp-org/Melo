import SwiftUI

/// Live 3-band audio-reactive orange equalizer bars for the active track row.
/// Uses real low/mid/high audio energy from AudioEngine when playing, falls back cleanly
/// to a calm static indicator under Reduce Motion or when paused.
struct AnimatedEqBars: View {
    let isPlaying: Bool
    var levels: AudioMeterLevels = .zero
    var color: Color = MeloTheme.accent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasLiveSignal: Bool {
        levels.peak > 0.015
    }

    var body: some View {
        Group {
            if !isPlaying || reduceMotion {
                HStack(alignment: .bottom, spacing: 2.2) {
                    bar(height: (isPlaying ? 0.56 : 0.38) * 13)
                    bar(height: (isPlaying ? 0.88 : 0.72) * 13)
                    bar(height: (isPlaying ? 0.46 : 0.28) * 13)
                }
                .frame(width: 13, height: 13, alignment: .bottom)
            } else if hasLiveSignal {
                HStack(alignment: .bottom, spacing: 2.2) {
                    bar(height: max(3.0, CGFloat(0.20 + 0.80 * levels.low) * 13))
                    bar(height: max(3.0, CGFloat(0.20 + 0.80 * levels.mid) * 13))
                    bar(height: max(3.0, CGFloat(0.20 + 0.80 * levels.high) * 13))
                }
                .frame(width: 13, height: 13, alignment: .bottom)
                .animation(.linear(duration: 0.05), value: levels)
            } else {
                // Gentle low-energy breath while audio buffer primes or in offline previews
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    HStack(alignment: .bottom, spacing: 2.2) {
                        bar(height: fallbackHeight(phase: 0.0, f1: 4.8, f2: 7.5, t: t))
                        bar(height: fallbackHeight(phase: 1.9, f1: 6.1, f2: 4.1, t: t))
                        bar(height: fallbackHeight(phase: 3.7, f1: 4.4, f2: 6.9, t: t))
                    }
                    .frame(width: 13, height: 13, alignment: .bottom)
                }
            }
        }
        .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }

    private func fallbackHeight(phase: Double, f1: Double, f2: Double, t: Double) -> CGFloat {
        let primary = 0.5 + 0.5 * sin(t * f1 + phase)
        let harmonic = 0.5 + 0.5 * sin(t * f2 + phase * 1.7 + 0.8)
        let organic = 0.22 + 0.72 * (primary * 0.62 + harmonic * 0.38)
        return CGFloat(organic) * 13
    }

    private func bar(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.0, style: .continuous)
            .fill(color)
            .frame(width: 2.6, height: max(2.6, height))
    }
}
