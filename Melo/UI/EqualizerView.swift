import SwiftUI

/// Compact 10-Band Parametric Equalizer with live animatable cubic-spline frequency curve,
/// trackpad haptic 0 dB detents, double-click band reset, and full VoiceOver support.
struct EqualizerView: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var lastPreampCrossedZero = false

    var body: some View {
        @Bindable var bindableStore = store

        VStack(spacing: 14) {
            // Preamp row (double-click label or value to snap to 0 dB)
            HStack(spacing: 10) {
                Text("PREAMP")
                    .font(MeloFont.mono(10, .semibold))
                    .foregroundStyle(MeloTheme.textSecondary)
                    .tracking(0.8)
                    .frame(width: 52, alignment: .leading)
                    .onTapGesture(count: 2) {
                        resetPreamp()
                    }
                    .hoverTip("Double-click to reset preamp to 0.0 dB")

                Slider(value: $bindableStore.eqPreamp, in: -12...12)
                    .tint(MeloTheme.accent)
                    .controlSize(.small)
                    .onChange(of: store.eqPreamp) { oldVal, newVal in
                        let crossed = (oldVal < 0 && newVal >= 0) || (oldVal > 0 && newVal <= 0)
                        if crossed && !lastPreampCrossedZero {
                            MeloHaptics.alignment()
                            lastPreampCrossedZero = true
                        } else if abs(newVal) > 0.6 {
                            lastPreampCrossedZero = false
                        }
                    }

                Text(String(format: "%+.1f dB", store.eqPreamp))
                    .font(MeloFont.mono(10.5, .medium))
                    .foregroundStyle(store.eqPreamp == 0 ? MeloTheme.textSecondary : MeloTheme.textPrimary)
                    .frame(width: 52, alignment: .trailing)
                    .contentTransition(.numericText())
                    .onTapGesture(count: 2) {
                        resetPreamp()
                    }
                    .hoverTip("Double-click to reset preamp to 0.0 dB")
            }
            .padding(.top, 14)
            .padding(.horizontal, 14)

            // 10-Band Vertical Sliders with Live Spline Curve Backdrop
            ZStack {
                // Studio reference gridlines (+12 / 0 / -12 dB) with clean left scale gutter
                VStack {
                    gridLine(label: "+12", emphasize: false)
                    Spacer()
                    gridLine(label: "0", emphasize: true)
                    Spacer()
                    gridLine(label: "-12", emphasize: false)
                }
                .padding(.top, 20)
                .padding(.bottom, 19)
                .padding(.horizontal, 8)

                // Live glowing cubic-spline frequency response curve
                let animGains = AnimatableEQGains(store.eqGains)
                ZStack {
                    EQSplineFillShape(gains: animGains)
                        .fill(
                            LinearGradient(
                                colors: store.isEQEnabled
                                    ? [
                                        Color.white.opacity(0.20),
                                        Color.white.opacity(0.03),
                                        Color.white.opacity(0.16)
                                    ]
                                    : [
                                        Color.white.opacity(0.08),
                                        Color.white.opacity(0.02),
                                        Color.white.opacity(0.08)
                                    ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    EQSplineCurveShape(gains: animGains)
                        .stroke(
                            store.isEQEnabled
                                ? LinearGradient(
                                    colors: [.white.opacity(0.75), .white, .white.opacity(0.75)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                : LinearGradient(
                                    colors: [MeloTheme.textMuted.opacity(0.55), MeloTheme.textMuted.opacity(0.55)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                        )
                        .shadow(
                            color: store.isEQEnabled ? Color.white.opacity(0.35) : .clear,
                            radius: 6
                        )
                }
                .padding(.top, 20)
                .padding(.bottom, 19)
                .padding(.leading, 26)
                .padding(.trailing, 10)
                .allowsHitTesting(false)
                .animation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion), value: store.eqGains)

                // Interactive 10-band sliders
                HStack(spacing: 4) {
                    ForEach(0..<10, id: \.self) { index in
                        VerticalEQSlider(
                            label: EQPreset.frequencyLabels[index],
                            value: store.eqGains[index],
                            isEnabled: store.isEQEnabled
                        ) { newGain in
                            store.setEQBand(index, gain: newGain)
                        }
                    }
                }
                .padding(.leading, 26)
                .padding(.trailing, 10)
                .animation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion), value: store.eqGains)
            }
            .frame(maxHeight: .infinity)
            .opacity(store.isEQEnabled ? 1.0 : 0.42)
            .animation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion), value: store.isEQEnabled)

            // Bottom status & reset bar
            HStack {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.isEQEnabled ? MeloTheme.accent : MeloTheme.textMuted)
                        .frame(width: 5, height: 5)
                    Text(store.isEQEnabled ? "Parametric Active · Double-click to reset" : "EQ Bypassed")
                        .font(.system(size: 10.5))
                        .foregroundStyle(MeloTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button("Reset Flat") {
                    withAnimation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion)) {
                        store.resetEQ()
                    }
                    MeloHaptics.alignment()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MeloTheme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private func resetPreamp() {
        withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
            store.eqPreamp = 0
        }
        MeloHaptics.alignment()
    }

    private func gridLine(label: String, emphasize: Bool) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(MeloFont.mono(8.5, .medium))
                .foregroundStyle(Color.white.opacity(emphasize ? 0.60 : 0.50))
                .frame(width: 18, alignment: .trailing)

            Rectangle()
                .fill(emphasize ? Color.white.opacity(0.14) : Color.white.opacity(0.05))
                .frame(height: emphasize ? 1 : 0.5)
        }
    }
}

// MARK: - Animatable 10-Band Vector for Smooth Preset Morphing

private struct AnimatableEQGains: VectorArithmetic, Equatable {
    var g0: Double; var g1: Double; var g2: Double; var g3: Double; var g4: Double
    var g5: Double; var g6: Double; var g7: Double; var g8: Double; var g9: Double

    static let zero = AnimatableEQGains(g0: 0, g1: 0, g2: 0, g3: 0, g4: 0, g5: 0, g6: 0, g7: 0, g8: 0, g9: 0)

    init(g0: Double, g1: Double, g2: Double, g3: Double, g4: Double,
         g5: Double, g6: Double, g7: Double, g8: Double, g9: Double) {
        self.g0 = g0; self.g1 = g1; self.g2 = g2; self.g3 = g3; self.g4 = g4
        self.g5 = g5; self.g6 = g6; self.g7 = g7; self.g8 = g8; self.g9 = g9
    }

    init(_ array: [Float]) {
        func val(_ i: Int) -> Double { i < array.count ? Double(array[i]) : 0 }
        self.init(
            g0: val(0), g1: val(1), g2: val(2), g3: val(3), g4: val(4),
            g5: val(5), g6: val(6), g7: val(7), g8: val(8), g9: val(9)
        )
    }

    var values: [Double] { [g0, g1, g2, g3, g4, g5, g6, g7, g8, g9] }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(
            g0: lhs.g0 + rhs.g0, g1: lhs.g1 + rhs.g1, g2: lhs.g2 + rhs.g2, g3: lhs.g3 + rhs.g3, g4: lhs.g4 + rhs.g4,
            g5: lhs.g5 + rhs.g5, g6: lhs.g6 + rhs.g6, g7: lhs.g7 + rhs.g7, g8: lhs.g8 + rhs.g8, g9: lhs.g9 + rhs.g9
        )
    }

    static func - (lhs: Self, rhs: Self) -> Self {
        Self(
            g0: lhs.g0 - rhs.g0, g1: lhs.g1 - rhs.g1, g2: lhs.g2 - rhs.g2, g3: lhs.g3 - rhs.g3, g4: lhs.g4 - rhs.g4,
            g5: lhs.g5 - rhs.g5, g6: lhs.g6 - rhs.g6, g7: lhs.g7 - rhs.g7, g8: lhs.g8 - rhs.g8, g9: lhs.g9 - rhs.g9
        )
    }

    mutating func scale(by rhs: Double) {
        g0 *= rhs; g1 *= rhs; g2 *= rhs; g3 *= rhs; g4 *= rhs
        g5 *= rhs; g6 *= rhs; g7 *= rhs; g8 *= rhs; g9 *= rhs
    }

    var magnitudeSquared: Double {
        g0*g0 + g1*g1 + g2*g2 + g3*g3 + g4*g4 + g5*g5 + g6*g6 + g7*g7 + g8*g8 + g9*g9
    }
}

private func eqControlPoints(gains: AnimatableEQGains, in rect: CGRect) -> [CGPoint] {
    let vals = gains.values
    let count = vals.count
    let spacing: CGFloat = 4
    let colWidth = (rect.width - spacing * CGFloat(count - 1)) / CGFloat(count)
    return vals.enumerated().map { idx, db in
        let x = rect.minX + CGFloat(idx) * (colWidth + spacing) + colWidth * 0.5
        let normalized = CGFloat((db + 12.0) / 24.0)
        let y = rect.minY + rect.height * (1.0 - max(0, min(1, normalized)))
        return CGPoint(x: x, y: y)
    }
}

private func catmullRomPath(through points: [CGPoint]) -> Path {
    var path = Path()
    guard points.count >= 2 else { return path }
    path.move(to: points[0])

    for i in 0..<(points.count - 1) {
        let p0 = i > 0 ? points[i - 1] : points[i]
        let p1 = points[i]
        let p2 = points[i + 1]
        let p3 = i + 2 < points.count ? points[i + 2] : points[i + 1]

        let cp1 = CGPoint(
            x: p1.x + (p2.x - p0.x) / 6.0,
            y: p1.y + (p2.y - p0.y) / 6.0
        )
        let cp2 = CGPoint(
            x: p2.x - (p3.x - p1.x) / 6.0,
            y: p2.y - (p3.y - p1.y) / 6.0
        )
        path.addCurve(to: p2, control1: cp1, control2: cp2)
    }
    return path
}

private struct EQSplineCurveShape: Shape {
    var gains: AnimatableEQGains
    var animatableData: AnimatableEQGains {
        get { gains }
        set { gains = newValue }
    }

    func path(in rect: CGRect) -> Path {
        catmullRomPath(through: eqControlPoints(gains: gains, in: rect))
    }
}

private struct EQSplineFillShape: Shape {
    var gains: AnimatableEQGains
    var animatableData: AnimatableEQGains {
        get { gains }
        set { gains = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let points = eqControlPoints(gains: gains, in: rect)
        guard let first = points.first, let last = points.last else { return Path() }
        let midY = rect.midY
        var path = catmullRomPath(through: points)
        path.addLine(to: CGPoint(x: last.x, y: midY))
        path.addLine(to: CGPoint(x: first.x, y: midY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Vertical Band Slider with Trackpad Detents & Double-Click Reset

private struct VerticalEQSlider: View {
    let label: String
    let value: Float // -12 ... +12
    let isEnabled: Bool
    let onChange: (Float) -> Void

    @State private var isDragging = false
    @State private var isHovered = false
    @State private var wasAtZero = false

    var body: some View {
        VStack(spacing: 7) {
            Text(value == 0 ? "0" : String(format: value == value.rounded() ? "%+.0f" : "%+.1f", value))
                .font(.system(size: 9.5, weight: isDragging ? .bold : .medium).monospacedDigit())
                .foregroundStyle(value == 0 ? MeloTheme.textMuted : MeloTheme.textPrimary)
                .fixedSize()
                .frame(height: 13)

            GeometryReader { geo in
                let height = max(1, geo.size.height)
                let normalized = CGFloat((value + 12) / 24)
                let thumbY = height * (1 - normalized)
                let midY = height * 0.5

                ZStack(alignment: .top) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isHovered || isDragging ? 0.16 : 0.09))
                        .frame(width: 2.6, height: height)

                    let barTop = min(midY, thumbY)
                    let barHeight = max(2, abs(thumbY - midY))
                    Capsule(style: .continuous)
                        .fill(
                            isEnabled
                                ? LinearGradient(
                                    colors: [.white, .white],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                : LinearGradient(
                                    colors: [MeloTheme.textMuted, MeloTheme.textMuted],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                        )
                        .frame(width: 3.0, height: barHeight)
                        .shadow(color: isEnabled && value != 0 ? Color.white.opacity(0.35) : .clear, radius: 4)
                        .offset(y: barTop)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .overlay(
                            Circle()
                                .strokeBorder(isDragging ? MeloTheme.accent : Color.black.opacity(0.22), lineWidth: isDragging ? 2 : 0.5)
                        )
                        .scaleEffect(isDragging ? 1.24 : (isHovered ? 1.12 : 1.0))
                        .shadow(color: isDragging ? MeloTheme.accent.opacity(0.6) : .black.opacity(0.55), radius: isDragging ? 5 : 2, y: 1)
                        .offset(y: max(0, min(height - 11, thumbY - 5.5)))
                        .animation(MeloMotion.micro, value: isDragging)
                        .animation(MeloMotion.micro, value: isHovered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { h in isHovered = h }
                .onTapGesture(count: 2) {
                    onChange(0)
                    MeloHaptics.alignment()
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            isDragging = true
                            let frac = 1.0 - max(0, min(1, gesture.location.y / height))
                            let db = Float(frac * 24.0 - 12.0)
                            let snapped = abs(db) < 0.45 ? 0.0 : (db * 2).rounded() / 2
                            if snapped == 0 && !wasAtZero {
                                MeloHaptics.alignment()
                                wasAtZero = true
                            } else if snapped != 0 {
                                wasAtZero = false
                            }
                            onChange(snapped)
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
            }

            Text(label)
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(isDragging ? .white : MeloTheme.textSecondary)
                .frame(height: 12)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) Hertz equalizer band")
        .accessibilityValue(String(format: "%+.1f decibels", value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(12, value + 1))
            case .decrement: onChange(max(-12, value - 1))
            @unknown default: break
            }
        }
    }
}
