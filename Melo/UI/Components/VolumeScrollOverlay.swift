import SwiftUI
import AppKit

/// Sits above the deck and turns scroll-wheel events into volume changes.
/// It only claims scroll events, so clicks and drags reach the controls underneath.
struct VolumeScrollOverlay: NSViewRepresentable {
    let onDelta: (Float) -> Void

    func makeNSView(context: Context) -> ScrollCaptureNSView {
        let view = ScrollCaptureNSView()
        view.onDelta = onDelta
        return view
    }

    func updateNSView(_ nsView: ScrollCaptureNSView, context: Context) {
        nsView.onDelta = onDelta
    }

    final class ScrollCaptureNSView: NSView {
        var onDelta: ((Float) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            let delta = Float(event.scrollingDeltaY)
            if abs(delta) > 0.1 {
                let scale: Float = event.hasPreciseScrollingDeltas ? 0.004 : 0.03
                onDelta?(delta * scale)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }
}
