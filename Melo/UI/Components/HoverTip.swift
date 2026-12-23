import SwiftUI

/// Label that appears shortly after the pointer rests on a control.
/// Controls publish it with `hoverTip(_:)`; `hoverTipLayer()` on the window root draws it above everything.
private struct HoverTip {
    let text: String
    let anchor: Anchor<CGRect>
}

private struct HoverTipKey: PreferenceKey {
    static let defaultValue: HoverTip? = nil

    static func reduce(value: inout HoverTip?, nextValue: () -> HoverTip?) {
        value = value ?? nextValue()
    }
}

extension EnvironmentValues {
    /// Shows the tip with this text without hovering, for offscreen renders.
    @Entry var pinnedHoverTip: String?
}

extension View {
    func hoverTip(_ text: String) -> some View {
        modifier(HoverTipModifier(text: text))
    }

    func hoverTipLayer() -> some View {
        overlayPreferenceValue(HoverTipKey.self) { tip in
            GeometryReader { geo in
                if let tip {
                    HoverTipLayout(target: geo[tip.anchor]) {
                        HoverTipBubble(text: tip.text)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: tip?.text)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct HoverTipModifier: ViewModifier {
    let text: String

    @Environment(\.pinnedHoverTip) private var pinnedTip
    @State private var isShown = false
    @State private var delay: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                delay?.cancel()
                guard hovering else {
                    isShown = false
                    return
                }
                delay = Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    if !Task.isCancelled { isShown = true }
                }
            }
            .onDisappear {
                delay?.cancel()
                isShown = false
            }
            .anchorPreference(key: HoverTipKey.self, value: .bounds) { anchor in
                isShown || pinnedTip == text ? HoverTip(text: text, anchor: anchor) : nil
            }
    }
}

private struct HoverTipBubble: View {
    let text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MeloTheme.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(shape.fill(Color(white: 0.22)).overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.75)))
            .compositingGroup()
            .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
    }
}

/// Centres the label under its control, or above it when there is no room, and keeps it inside the window.
struct HoverTipLayout: Layout {
    let target: CGRect

    static func origin(for size: CGSize, target: CGRect, in container: CGSize) -> CGPoint {
        let margin: CGFloat = 6, gap: CGFloat = 5
        let x = max(margin, min(target.midX - size.width / 2, container.width - size.width - margin))
        let below = target.maxY + gap
        let fitsBelow = below + size.height + margin <= container.height
        return CGPoint(x: x, y: fitsBelow ? below : target.minY - gap - size.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width - 12, height: nil))
            let origin = Self.origin(for: size, target: target, in: bounds.size)
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(size))
        }
    }
}
