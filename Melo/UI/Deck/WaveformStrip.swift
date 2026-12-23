import SwiftUI

/// Full-track waveform with a red playhead. Click or drag to seek.
struct WaveformStrip: View {
    @Environment(PlayerStore.self) private var store

    @State private var amplitudes: [Float] = []
    @State private var hoverFraction: Double?
    @State private var lastBoundary = 0

    static let barCount = 108
    /// Keeps the first and last bar clear of the round ends.
    nonisolated static let endInset: CGFloat = 15

    var body: some View {
        GeometryReader { geo in
            let span = max(1, geo.size.width - Self.endInset * 2)

            ZStack(alignment: .topLeading) {
                WellShape(Capsule(style: .circular))

                Rectangle()
                    .fill(MeloTheme.gridLine)
                    .frame(width: span, height: 1)
                    .offset(x: Self.endInset, y: geo.size.height / 2 - 0.5)

                WaveformBars(
                    amplitudes: amplitudes,
                    playedBars: Int((store.displayProgress * Double(Self.barCount)).rounded(.up)),
                    hasTrack: store.currentTrack != nil
                )
                .equatable()
                .frame(width: span, height: geo.size.height - 10)
                .offset(x: Self.endInset, y: 5)

                if store.currentTrack != nil {
                    Playhead(span: span, height: geo.size.height)
                    if let hoverFraction, store.displayDuration > 0 {
                        hoverMarker(hoverFraction, span: span, height: geo.size.height)
                    }
                }
            }
            .contentShape(Capsule(style: .circular))
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverFraction = Self.fraction(at: point.x, span: span)
                case .ended: hoverFraction = nil
                }
            }
            .gesture(seekGesture(span: span), isEnabled: store.currentTrack != nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Track.formatTime(store.currentTime)) of \(Track.formatTime(store.displayDuration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: store.seekRelative(5)
            case .decrement: store.seekRelative(-5)
            @unknown default: break
            }
        }
        .task(id: store.currentTrack?.url) {
            amplitudes = []
            guard let url = store.currentTrack?.url else { return }
            let result = await WaveformAnalyzer.amplitudes(url: url, barCount: Self.barCount)
            if !Task.isCancelled, let result {
                amplitudes = result
            }
        }
    }

    // MARK: - Seeking

    nonisolated static func fraction(at x: CGFloat, span: CGFloat) -> Double {
        max(0, min(1, Double((x - endInset) / span)))
    }

    private func seekGesture(span: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard store.displayDuration > 0 else { return }
                let position = Self.fraction(at: value.location.x, span: span)
                let boundary = position <= 0.004 ? -1 : (position >= 0.996 ? 1 : 0)
                if boundary != 0 && boundary != lastBoundary { MeloHaptics.alignment() }
                lastBoundary = boundary
                hoverFraction = nil
                store.isScrubbing = true
                store.scrubPreviewTime = position * store.displayDuration
            }
            .onEnded { value in
                lastBoundary = 0
                store.isScrubbing = false
                guard store.displayDuration > 0 else { return }
                store.seek(to: Self.fraction(at: value.location.x, span: span) * store.displayDuration)
            }
    }

    private func hoverMarker(_ fraction: Double, span: CGFloat, height: CGFloat) -> some View {
        let x = Self.endInset + span * fraction
        let labelX = min(max(x, Self.endInset + 22), Self.endInset + span - 22)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.white.opacity(0.5))
                .frame(width: 1, height: height - 8)
                .offset(x: x - 0.5, y: 4)
            Text(Track.formatTime(fraction * store.displayDuration))
                .font(MeloFont.mono(10, .medium))
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, 4)
                .background(Color.black.opacity(0.85))
                .frame(width: 60, height: height)
                .offset(x: labelX - 30)
        }
        .allowsHitTesting(false)
    }
}

private struct WaveformBars: View, Equatable {
    let amplitudes: [Float]
    let playedBars: Int
    let hasTrack: Bool

    var body: some View {
        Canvas { context, size in
            guard hasTrack else { return }
            let count = WaveformStrip.barCount
            let pitch = size.width / CGFloat(count)
            for index in 0..<count {
                let amplitude = index < amplitudes.count ? amplitudes[index] : 0
                // Exponent 0.6 puts -10 dB halfway up.
                let height = max(2, size.height * CGFloat(pow(amplitude, 0.6)))
                let rect = CGRect(x: CGFloat(index) * pitch + (pitch - 1.5) / 2, y: (size.height - height) / 2, width: 1.5, height: height)
                context.fill(Path(rect), with: .color(index < playedBars ? .white : Color(white: 0.40)))
            }
        }
    }
}

/// Split out so the waveform does not redraw on every tick.
private struct Playhead: View {
    @Environment(PlayerStore.self) private var store
    let span: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().frame(width: 1.5, height: height - 6)
            Circle().frame(width: 6, height: 6)
        }
        .foregroundStyle(MeloTheme.accent)
        .frame(width: 8)
        .offset(x: WaveformStrip.endInset + span * store.displayProgress - 4, y: 3)
    }
}
