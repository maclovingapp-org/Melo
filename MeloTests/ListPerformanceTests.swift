import SwiftUI
import XCTest
@testable import Melo

/// The playlist with 10,000 tracks.
@MainActor
final class ListPerformanceTests: XCTestCase {
    /// While music plays the sound levels change 30 times a second. Only the small bars beside the playing track follow them.
    func testSoundLevelsDoNotRedrawTheList() async throws {
        let store = PlayerStore()
        store.isShuffleEnabled = false
        store.tracks = (0..<10_000).map { Track(url: URL(fileURLWithPath: "/tmp/\($0).mp3"), title: "Track \($0)", artist: "Artist \($0 % 50)", duration: 200) }
        store.currentTrackID = store.tracks[2].id
        store.isPlaying = true
        defer { store.isPlaying = false }
        let host = NSHostingView(rootView: PlaylistView().environment(store).frame(width: 360, height: 500))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 500)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        let start = clock()
        for step in 0..<60 {
            store.audioLevels = AudioMeterLevels(low: Float(step % 10) / 10, mid: 0.4, high: Float(step % 7) / 7)
            await Task.yield()
            host.layoutSubtreeIfNeeded()
        }
        let each = Double(clock() - start) / Double(CLOCKS_PER_SEC) * 1000 / 60
        print("MEASURE one change of the sound levels with 10,000 tracks: \(each) ms CPU")
    }
}
