import SwiftUI

/// A black recess milled into the chassis, with light catching its lower lip.
struct WellShape<S: InsettableShape>: View {
    let shape: S
    init(_ shape: S) { self.shape = shape }

    var body: some View {
        shape
            .fill(MeloTheme.well)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(colors: [.black, .white.opacity(0.13)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            )
    }
}

/// A key standing slightly proud of its well.
struct RaisedShape<S: InsettableShape>: View {
    let shape: S
    init(_ shape: S) { self.shape = shape }

    var body: some View {
        shape
            .fill(MeloTheme.raised)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            )
    }
}

struct DeckPressStyle: ButtonStyle {
    /// Glass keys dim only their symbol, so nothing shines through the lens.
    var dimsWhenDisabled = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .opacity(isEnabled || !dimsWhenDisabled ? 1 : 0.45)
            .animation(MeloMotion.micro, value: configuration.isPressed)
    }
}

/// Small round dark key with a lit state.
struct RoundKey: View {
    let icon: String
    let isOn: Bool
    var showsDot = false
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn ? MeloTheme.textPrimary : (isHovered ? MeloTheme.textPrimary : MeloTheme.textSecondary))
                .frame(width: 36, height: 36)
                .background {
                    Circle()
                        .fill(Color(white: 0.05))
                        .overlay(Circle().strokeBorder(.white.opacity(isOn ? 0.30 : 0.06), lineWidth: 1))
                }
                .overlay(alignment: .topTrailing) {
                    if showsDot {
                        Circle().fill(MeloTheme.accentBright).frame(width: 5, height: 5).offset(x: -3, y: 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(DeckPressStyle())
        .onHover { isHovered = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
    }
}

/// Domed glass transport button in a black socket.
struct GlassBall<Icon: View>: View {
    let size: CGFloat
    let tint: Color?
    var iconColor: Color = .white
    let help: String
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                WellShape(Circle())
                dome
                    .clipShape(Circle())
                    .padding(2)
                icon()
                    .foregroundStyle(iconColor)
                    .opacity(isEnabled ? 1 : 0.4)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(DeckPressStyle(dimsWhenDisabled: false))
        .onHover { isHovered = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
    }

    private var dome: some View {
        ZStack {
            Circle().fill(
                RadialGradient(
                    colors: tint.map { [$0.opacity(0.78), $0] } ?? [Color(white: 0.07), Color(white: 0.20)],
                    center: UnitPoint(x: 0.5, y: 0.36),
                    startRadius: 0,
                    endRadius: size * 0.6
                )
            )
            // Window light on top of the dome
            EllipticalGradient(colors: [.white.opacity(isHovered ? 0.42 : 0.28), .clear], center: .center)
                .frame(width: size * 0.66, height: size * 0.36)
                .offset(y: -size * 0.30)
            Circle().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.12), .white.opacity(0.34)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        }
        .opacity(isEnabled ? 1 : 0.6)
    }
}
