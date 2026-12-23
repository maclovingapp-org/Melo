import SwiftUI
import AppKit

/// Pure borderless dark floating-capable macOS window.
/// Eliminates NSTitlebarContainerView completely so macOS can never draw a white titlebar strip
/// or intercept clicks in the top 32pt chrome, while keeping full keyboard focus, resizing,
/// window dragging, and authentic rounded drop shadows.
final class MeloWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class MeloWindowManager {
    private(set) var window: MeloWindow?
    private var lastExpandedHeight: CGFloat = MeloTheme.expandedHeight
    private var lastMiniState: Bool = false

    func createAndShow(store: PlayerStore) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let initialRect = NSRect(
            x: 0,
            y: 0,
            width: MeloTheme.compactWidth,
            height: store.isMiniMode ? MeloTheme.miniHeight : MeloTheme.expandedHeight
        )

        let win = MeloWindow(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        win.title = "Melo"
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.managed, .fullScreenNone]
        win.level = store.isAlwaysOnTop ? .floating : .normal

        let rootView = MainPlayerView()
            .environment(store)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: initialRect.size)
        hostingView.autoresizingMask = [.width, .height]
        // As the window's own content view, SwiftUI keeps replacing minSize and maxSize,
        // so it sits inside a plain container instead.
        let container = NSView(frame: hostingView.frame)
        container.addSubview(hostingView)
        win.contentView = container

        applySizeLimits(to: win, isMiniMode: store.isMiniMode)
        win.setContentSize(initialRect.size)
        win.center()
        if !MeloRuntime.isRunningTests {
            win.makeKeyAndOrderFront(nil)
        }
        win.invalidateShadow()

        self.window = win
        self.lastMiniState = store.isMiniMode
    }

    private func applySizeLimits(to win: NSWindow, isMiniMode: Bool) {
        let width = MeloTheme.widthRange
        let height = isMiniMode ? MeloTheme.miniHeight...MeloTheme.miniHeight : MeloTheme.expandedHeightRange
        win.minSize = NSSize(width: width.lowerBound, height: height.lowerBound)
        win.maxSize = NSSize(width: width.upperBound, height: height.upperBound)
    }

    func update(isMiniMode: Bool, isAlwaysOnTop: Bool) {
        guard let win = window else { return }

        let targetLevel: NSWindow.Level = isAlwaysOnTop ? .floating : .normal
        if win.level != targetLevel {
            win.level = targetLevel
        }

        if lastMiniState != isMiniMode {
            lastMiniState = isMiniMode
            var frame = win.frame

            if isMiniMode {
                if frame.height > MeloTheme.miniHeight + 20 {
                    lastExpandedHeight = frame.height
                }
                let delta = frame.height - MeloTheme.miniHeight
                frame.origin.y += delta // Keep top edge anchored smoothly
                frame.size.height = MeloTheme.miniHeight
            } else {
                let targetHeight = max(440, lastExpandedHeight)
                let delta = targetHeight - frame.height
                frame.origin.y -= delta // Expand downward from top edge
                frame.size.height = targetHeight
            }
            applySizeLimits(to: win, isMiniMode: isMiniMode)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                win.animator().setFrame(frame, display: true)
            } completionHandler: {
                Task { @MainActor in
                    win.invalidateShadow()
                }
            }
        }
    }
}

/// Bridges reactive SwiftUI state changes (`isMiniMode`, `isAlwaysOnTop`) to `MeloWindowManager`.
struct WindowStateSync: ViewModifier {
    let isMiniMode: Bool
    let isAlwaysOnTop: Bool
    let onUpdate: (Bool, Bool) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: isMiniMode) { _, newMini in
                onUpdate(newMini, isAlwaysOnTop)
            }
            .onChange(of: isAlwaysOnTop) { _, newTop in
                onUpdate(isMiniMode, newTop)
            }
    }
}
