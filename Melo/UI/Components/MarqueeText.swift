import SwiftUI

/// Silky 60fps horizontal marquee text with soft edge-fade masks when overflowing.
/// Remains crisp and zero-CPU when the text fits cleanly inside its container.
struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color
    var tracking: CGFloat = -0.2
    var speed: Double = 26 // points per second
    var pauseDuration: Double = 2.2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var animationStartDate: Date = .now

    private let gap: CGFloat = 46

    private var needsScroll: Bool {
        !reduceMotion && textWidth > containerWidth + 2 && containerWidth > 0
    }

    var body: some View {
        GeometryReader { geo in
            let availWidth = geo.size.width
            ZStack(alignment: .leading) {
                // Hidden measurer
                Text(text)
                    .font(font)
                    .tracking(tracking)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .background(
                        GeometryReader { textGeo in
                            Color.clear
                                .onAppear {
                                    textWidth = textGeo.size.width
                                    containerWidth = availWidth
                                    animationStartDate = .now
                                }
                                .onChange(of: text) { _, _ in
                                    textWidth = textGeo.size.width
                                    animationStartDate = .now
                                }
                                .onChange(of: textGeo.size.width) { _, newVal in
                                    textWidth = newVal
                                }
                        }
                    )

                if needsScroll {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                        let offset = computeOffset(at: context.date)
                        HStack(spacing: gap) {
                            Text(text)
                                .font(font)
                                .tracking(tracking)
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .fixedSize()
                            Text(text)
                                .font(font)
                                .tracking(tracking)
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .offset(x: -offset)
                    }
                    .mask(edgeFadeMask)
                } else {
                    Text(text)
                        .font(font)
                        .tracking(tracking)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: availWidth, alignment: .leading)
            .clipped()
            .onChange(of: availWidth) { _, newVal in
                containerWidth = newVal
            }
        }
        .frame(height: 24)
    }

    private func computeOffset(at now: Date) -> CGFloat {
        let cycleDistance = textWidth + gap
        let scrollTime = Double(cycleDistance) / speed
        let totalCycle = pauseDuration + scrollTime
        guard totalCycle > 0 else { return 0 }
        let elapsed = max(0, now.timeIntervalSince(animationStartDate))
        let cyclePos = elapsed.truncatingRemainder(dividingBy: totalCycle)
        if cyclePos < pauseDuration {
            return 0
        }
        return CGFloat((cyclePos - pauseDuration) * speed)
    }

    private var edgeFadeMask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 10)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 16)
        }
    }
}
