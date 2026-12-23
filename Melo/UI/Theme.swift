import SwiftUI
import AppKit

/// Palette and metrics of the hardware deck: graphite chassis, black wells, white legends, green for play, red for the rest.
enum MeloTheme {
    static let accent = Color(red: 0.863, green: 0.106, blue: 0.165)         // #DC1B2A
    /// Lighter red for small text and symbols, so they stay readable on black.
    static let accentBright = Color(red: 1.000, green: 0.302, blue: 0.345)   // #FF4D58
    /// Play key and everything that says "playing".
    static let play = Color(red: 0.188, green: 0.820, blue: 0.345)           // #30D158
    /// Darker shade for the bars on the white playing row.
    static let playOnLight = Color(red: 0.090, green: 0.620, blue: 0.220)    // #179E38
    static let accentGlow = accent.opacity(0.55)

    // Surfaces
    static let windowBg = Color(white: 0.118)        // chassis #1E1E1E
    static let well = Color.black                    // recessed areas
    static let raised = Color(white: 0.125)          // keys sitting in a well
    static let subHeaderBg = Color(white: 0.098)     // popovers and sheets
    static let rowHoverBg = Color(white: 0.110)
    static let rowSelectedBg = Color(white: 0.160)

    // Bright active row, matching the deck's white key
    static let activeRowBg = Color(white: 0.940)
    static let activeRowPrimary = Color(white: 0.060)
    static let activeRowSecondary = Color(white: 0.340)

    // Legends
    static let textPrimary = Color(white: 0.950)
    static let textSecondary = Color(white: 0.640)
    static let textMuted = Color(white: 0.500)

    // Lines
    static let hairlineLight = Color.white.opacity(0.09)
    static let gridLine = Color.white.opacity(0.14)

    /// Cold backlight of the display when a track has no artwork to take a colour from.
    /// Blue-white light of the spectrum glow. At the glow's opacities it lands on `displayGlow`.
    static let displayLight = Color(red: 0.62, green: 0.84, blue: 0.97)
    static let displayGlow = Color(red: 0.255, green: 0.380, blue: 0.440)

    // Dimensions: same compact footprint as before the redesign
    static let compactWidth: CGFloat = 348
    static let widthRange: ClosedRange<CGFloat> = 320...480
    static let expandedHeight: CGFloat = 600
    static let expandedHeightRange: ClosedRange<CGFloat> = 400...1100
    static let miniHeight: CGFloat = 199
    static let inset: CGFloat = 6
    static let cornerRadius: CGFloat = 18
    /// Concentric with the window corner.
    static let wellRadius: CGFloat = cornerRadius - inset
}

enum MeloFont {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let counter = mono(19, .light)
    static let legend = mono(11, .semibold)
    static let rowTitle = Font.system(size: 13, weight: .medium)
    static let rowTitleActive = Font.system(size: 13, weight: .semibold)
    static let rowArtist = Font.system(size: 12)
    static let rowMeta = mono(11)
}

enum MeloMotion {
    static let micro = Animation.spring(response: 0.16, dampingFraction: 0.86)
    static let snappy = Animation.spring(response: 0.24, dampingFraction: 0.88)
    static let smooth = Animation.spring(response: 0.34, dampingFraction: 1.0)
    static let tabGlide = Animation.spring(response: 0.30, dampingFraction: 0.86)

    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : animation
    }
}

/// Tactile Force Touch / Trackpad haptic detents for precision macOS audio controls.
@MainActor
enum MeloHaptics {
    static func alignment() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    static func generic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

/// Reusable AppKit drag handle placed behind non-interactive window chrome so click-dragging
/// moves the borderless window reliably on every macOS version.
struct WindowDragBackground: NSViewRepresentable {
    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

/// Soft top & bottom gradient mask so scrolling lists melt seamlessly under chrome edges.
struct ScrollEdgeFadeMask: View {
    var topHeight: CGFloat = 10
    var bottomHeight: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            if topHeight > 0 {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: topHeight)
            }
            Rectangle().fill(.black)
            if bottomHeight > 0 {
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: bottomHeight)
            }
        }
    }
}
