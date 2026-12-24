import XCTest
import SwiftUI
import AVFoundation
@testable import Melo

@MainActor
final class DeckTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MeloDeck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Stereo tone whose loudness follows `envelope` (0...1 position → amplitude).
    private func makeWAV(seconds: Double, envelope: (Double) -> Float) throws -> URL {
        let url = directory.appendingPathComponent("tone-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 2)!
        let frames = AVAudioFrameCount(seconds * 22_050)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let value = sinf(Float(i) * 2 * .pi * 440 / 22_050) * envelope(Double(i) / Double(frames))
            buffer.floatChannelData![0][i] = value
            buffer.floatChannelData![1][i] = value
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 22_050, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false
        ])
        try file.write(from: buffer)
        return url
    }

    // MARK: - Waveform

    func testWaveformFollowsLoudness() async throws {
        let url = try makeWAV(seconds: 8) { $0 < 0.5 ? 0.1 : 0.8 }
        let result = await WaveformAnalyzer.amplitudes(url: url, barCount: 40)
        let bars = try XCTUnwrap(result)
        XCTAssertEqual(bars.count, 40)
        XCTAssertEqual(bars[8], 0.1, accuracy: 0.03)
        XCTAssertEqual(bars[32], 0.8, accuracy: 0.05)
    }

    func testWaveformOfVeryShortClipHasNoHoles() async throws {
        let url = try makeWAV(seconds: 0.4) { _ in 0.5 }
        let result = await WaveformAnalyzer.amplitudes(url: url, barCount: 108)
        let bars = try XCTUnwrap(result)
        XCTAssertTrue(bars.allSatisfy { $0 > 0.2 })
    }

    func testWaveformIsNilForMissingFileAndCancelledTask() async throws {
        let missing = await WaveformAnalyzer.amplitudes(url: directory.appendingPathComponent("none.flac"), barCount: 10)
        XCTAssertNil(missing)

        let url = try makeWAV(seconds: 30) { _ in 0.5 }
        let task = Task.detached { await WaveformAnalyzer.amplitudes(url: url, barCount: 10) }
        task.cancel()
        let cancelled = await task.value
        XCTAssertNil(cancelled)
    }

    // MARK: - Scales and readouts

    private func tone(hz: Double, amplitude: Double, count: Int) -> [Float] {
        let step: Double = 2 * Double.pi * hz / 48_000
        return (0..<count).map { index -> Float in Float(amplitude * sin(step * Double(index))) }
    }

    func testSpectrumPutsATonePerBandInOrder() {
        func levels(hz: Double, amplitude: Double = 0.5) -> [Float] {
            let samples = tone(hz: hz, amplitude: amplitude, count: 4800)
            return SpectrumAnalyzer(sampleRate: 48_000).process(left: samples, right: samples, count: samples.count)
        }
        func loudest(_ hz: Double) -> Int {
            let bands = levels(hz: hz)
            return bands.firstIndex(of: bands.max()!)!
        }
        let order = [60.0, 120, 250, 500, 1_000, 2_000, 4_000, 8_000, 15_000].map(loudest)
        XCTAssertEqual(order, Array(Set(order)).sorted(), "bass is on the left and each octave has its own column")
        XCTAssertEqual(order.first, 1)
        XCTAssertEqual(order.last, SpectrumAnalyzer.bandCount - 1)

        XCTAssertGreaterThan(levels(hz: 1_000).max()!, 0.85)
        XCTAssertGreaterThan(levels(hz: 1_000).max()!, levels(hz: 1_000, amplitude: 0.05).max()! + 0.2)
        XCTAssertEqual(levels(hz: 1_000, amplitude: 0), SpectrumAnalyzer.silence)
    }

    func testSpectrumKeepsHistoryAcrossSmallBuffers() {
        let samples = tone(hz: 1_000, amplitude: 0.5, count: 4096)
        let whole = SpectrumAnalyzer(sampleRate: 48_000).process(left: samples, right: samples, count: 4096)
        let pieces = SpectrumAnalyzer(sampleRate: 48_000)
        var last: [Float] = []
        samples.withUnsafeBufferPointer { buffer in
            for start in stride(from: 0, to: 4096, by: 512) {
                last = pieces.process(left: buffer.baseAddress! + start, right: buffer.baseAddress! + start, count: 512)
            }
        }
        for (a, b) in zip(whole, last) { XCTAssertEqual(a, b, accuracy: 0.001) }
    }

    func testSpectrumRisesFasterThanItFalls() {
        let full = [Float](repeating: 1, count: SpectrumAnalyzer.bandCount)
        let up = SpectrumAnalyzer.eased(SpectrumAnalyzer.silence, toward: full)[0]
        let down = 1 - SpectrumAnalyzer.eased(full, toward: SpectrumAnalyzer.silence)[0]
        XCTAssertGreaterThan(up, down * 2)
        XCTAssertGreaterThan(down, 0)
    }

    func testStoppingSettlesTheSpectrum() {
        let store = PlayerStore()
        store.spectrum = [Float](repeating: 0.8, count: SpectrumAnalyzer.bandCount)
        store.isPlaying = true
        store.pause()
        XCTAssertEqual(store.spectrum, SpectrumAnalyzer.silence)
    }

    func testSeekPositionMapsTheWholeTrackAndClampsAtTheEnds() {
        let inset = WaveformStrip.endInset
        XCTAssertEqual(WaveformStrip.fraction(at: inset, span: 300), 0)
        XCTAssertEqual(WaveformStrip.fraction(at: inset + 150, span: 300), 0.5, accuracy: 0.0001)
        XCTAssertEqual(WaveformStrip.fraction(at: inset + 300, span: 300), 1)
        XCTAssertEqual(WaveformStrip.fraction(at: -20, span: 300), 0)
        XCTAssertEqual(WaveformStrip.fraction(at: 900, span: 300), 1)
    }

    func testHoverTipStaysInsideTheWindow() {
        let window = CGSize(width: 320, height: 172)
        for x in stride(from: CGFloat(0), through: 294, by: 14) {
            for y in stride(from: CGFloat(0), through: 146, by: 14) {
                let target = CGRect(x: x, y: y, width: 26, height: 26)
                let frame = CGRect(origin: HoverTipLayout.origin(for: CGSize(width: 180, height: 22), target: target, in: window),
                                   size: CGSize(width: 180, height: 22))
                XCTAssertTrue(CGRect(origin: .zero, size: window).contains(frame), "\(target)")
                XCTAssertFalse(frame.intersects(target), "\(target)")
            }
        }
    }

    func testEveryTabFitsTheNarrowestWindow() {
        let store = PlayerStore()
        for tab in [PlayerTab.playlist, .collections, .equalizer] {
            store.activeTab = tab
            let width = MeloTheme.widthRange.lowerBound
            let host = NSHostingController(rootView: MainPlayerView().environment(store))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: CGSize(width: width, height: 400)).width, width, "\(tab)")
        }
    }

    func testDeckReadouts() {
        XCTAssertEqual(Track.formatDeckTime(547), "0.09.07")
        XCTAssertEqual(Track.formatDeckTime(3_723.9), "1.02.03")
        XCTAssertEqual(Track.formatDeckTime(.nan), "0.00.00")
        let url = URL(fileURLWithPath: "/tmp/a.flac")
        XCTAssertEqual(Track(url: url, title: "", bitDepth: 24, sampleRateHz: 96_000).rateAndDepthLabel, "96/24")
        XCTAssertEqual(Track(url: url, title: "", sampleRateHz: 44_100).rateAndDepthLabel, "44.1 KHZ")
    }

    func testTestHostNeverShowsItsWindow() throws {
        let window = try XCTUnwrap(NSApp.windows.first { $0 is MeloWindow })
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(window.frame.width, MeloTheme.compactWidth)
        XCTAssertEqual(window.minSize, NSSize(width: 320, height: MeloTheme.expandedHeightRange.lowerBound))
        XCTAssertTrue(NSApp.mainMenu?.items.first?.submenu?.items.contains { $0.keyEquivalent == "," } == true, "the options popover opens Settings through this item")
        XCTAssertEqual(window.maxSize, NSSize(width: 480, height: 1100))
        for width in [CGFloat(320), 480, 348] {
            window.setContentSize(NSSize(width: width, height: 600))
            XCTAssertEqual(window.contentView?.subviews.first?.frame.size, NSSize(width: width, height: 600))
        }
    }

    // MARK: - Offscreen renders

    /// Renders every main state without showing a window. Set TEST_RUNNER_MELO_SNAPSHOT_DIR to keep the PNGs.
    func testDeckRendersEveryState() async throws {
        let audio = try makeWAV(seconds: 279) { p in
            Float(0.12 + 0.5 * abs(sin(p * 23)) * (0.4 + 0.6 * abs(sin(p * 91))) + (Int(p * 151) % 19 == 0 ? 0.3 : 0))
        }
        let titles = [("Night Drive", "Mira Sol"), ("Paper Lanterns", "The Low Tides"), ("Static Bloom", "Kestrel"),
                      ("A Very Long Title That Needs To Scroll Across The Display (2026 Remaster)", "An Orchestra With A Long Name"),
                      ("বৃষ্টির গান", "অনন্যা"), ("Harbour Lights In November", "Noor & Finch Ensemble"), ("Slow Machine", "Kestrel"), ("Afterglow", "Mira Sol")]
        let tracks = titles.enumerated().map { index, item in
            Track(url: index == 0 ? audio : URL(fileURLWithPath: "/tmp/\(index).flac"), title: item.0, artist: item.1,
                  duration: 279 - Double(index) * 13, codecName: index % 3 == 2 ? "MP3" : "FLAC", bitrateKbps: 2_304,
                  bitDepth: index % 3 == 2 ? 0 : 24, sampleRateHz: 96_000, isLossless: index % 3 != 2)
        }

        func playingStore() -> PlayerStore {
            let store = PlayerStore()
            store.tracks = tracks
            store.currentTrackID = tracks[0].id
            store.selectedTrackID = tracks[2].id
            store.currentTime = 137
            store.isPlaying = true
            store.isMuted = false
            store.isShuffleEnabled = false
            store.repeatMode = .off
            store.isEQEnabled = false
            store.isMiniMode = false
            store.isAlwaysOnTop = false
            store.activeTab = .playlist
            store.showRemainingTime = true
            store.audioLevels = AudioMeterLevels(low: 0.7, mid: 0.9, high: 0.5)
            store.spectrum = [0.62, 0.78, 0.86, 0.80, 0.66, 0.58, 0.64, 0.72, 0.60, 0.48, 0.55, 0.63,
                              0.52, 0.41, 0.46, 0.54, 0.43, 0.34, 0.39, 0.30, 0.25, 0.28, 0.18, 0.12]
            return store
        }

        let empty = PlayerStore()
        empty.tracks = []
        empty.collections = []
        empty.currentTrackID = nil
        try await render("empty", store: empty)
        try await render("queue", store: playingStore(), settle: .seconds(2))
        try await render("wide", store: playingStore(), width: MeloTheme.widthRange.upperBound, settle: .seconds(2))

        let mini = playingStore()
        mini.isMiniMode = true
        mini.isAlwaysOnTop = true
        mini.isMuted = true
        mini.isShuffleEnabled = true
        mini.repeatMode = .one
        mini.isEQEnabled = true
        mini.currentTrackID = tracks[3].id
        try await render("mini", store: mini)

        let loud = playingStore()
        loud.isMiniMode = true
        loud.spectrum = [Float](repeating: 1, count: SpectrumAnalyzer.bandCount)
        try await render("loud", store: loud)

        let treble = playingStore()
        treble.isMiniMode = true
        treble.spectrum = [0.30, 0.38, 0.25, 0.20, 0.28, 0.42, 0.55, 0.48, 0.35, 0.30, 0.44, 0.62,
                           0.74, 0.66, 0.50, 0.38, 0.33, 0.46, 0.60, 0.68, 0.57, 0.40, 0.26, 0.18]
        try await render("treble", store: treble)

        let paused = playingStore()
        paused.isMiniMode = true
        paused.isPlaying = false
        paused.spectrum = SpectrumAnalyzer.silence
        try await render("paused", store: paused)

        let equalizer = playingStore()
        equalizer.activeTab = .equalizer
        equalizer.applyEQPreset(.rock)
        equalizer.isEQEnabled = true
        equalizer.eqGains[4] = -10.5
        try await render("equalizer", store: equalizer)

        let collections = playingStore()
        collections.collections = [
            SavedCollection(name: "Evening Listening", tracks: Array(tracks.prefix(4))),
            SavedCollection(name: "Work", tracks: Array(tracks.suffix(3)))
        ]
        collections.activeTab = .collections
        try await render("collections", store: collections)
        collections.selectedCollectionID = collections.collections[0].id
        try await render("collection-detail", store: collections, width: MeloTheme.widthRange.lowerBound)

        let search = playingStore()
        search.isSearchVisible = true
        search.searchQuery = "kes"
        try await render("search-min", store: search, width: MeloTheme.widthRange.lowerBound, height: MeloTheme.expandedHeightRange.lowerBound)

        let tip = playingStore()
        XCTAssertFalse(tip.isQueueScrollable)
        try await render("tip-short", store: tip, tip: "Clear Playlist (⌘K)")
        XCTAssertFalse(tip.isQueueScrollable, "8 tracks fit in the default window")

        let long = playingStore()
        long.tracks += (8..<30).map { Track(url: URL(fileURLWithPath: "/tmp/\($0).flac"), title: "Track \($0)", duration: 200) }
        try await render("tip-long", store: long, tip: "Scroll to Playing Track (⌘L)")
        XCTAssertTrue(long.isQueueScrollable)
        long.searchQuery = "Night"
        try await render("long-filtered", store: long)
        XCTAssertFalse(long.isQueueScrollable, "a short search result needs no scrolling")

        try await render("tip-mini", store: mini, tip: "Next Track (⌘→)")

        try await renderView("options", OptionsPopover().environment(playingStore()))
        let files = DefaultPlayer(system: .init(handler: { _ in nil }, setHandler: { _, _ in }))
        for category in SettingsCategory.allCases {
            try await renderView("settings-\(category.rawValue)", SettingsView(updates: MeloAppDelegate.shared?.macloving.updates, category: category, defaultPlayer: files).environment(playingStore()).background(Color(nsColor: .windowBackgroundColor)))
        }
        try await renderView("settings-search", SettingsView(updates: nil, query: "sound", defaultPlayer: files).environment(playingStore()).background(Color(nsColor: .windowBackgroundColor)))
        try await renderView("info", TrackInfoPopover().environment(playingStore()))
    }

    private func render(_ name: String, store: PlayerStore, width: CGFloat = MeloTheme.compactWidth,
                        height: CGFloat = MeloTheme.expandedHeight, settle: Duration = .milliseconds(400), tip: String? = nil) async throws {
        let size = CGSize(width: width, height: store.isMiniMode ? MeloTheme.miniHeight : height)
        let view = MainPlayerView().environment(store).environment(\.pinnedHoverTip, tip).frame(width: size.width, height: size.height)
        let bitmap = try await renderView(name, view, settle: settle)
        XCTAssertEqual(bitmap.size.width, size.width, accuracy: 1)
        XCTAssertEqual(bitmap.size.height, size.height, accuracy: 1, "\(name) does not fit its window")
    }

    @discardableResult
    private func renderView(_ name: String, _ view: some View, settle: Duration = .milliseconds(400)) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: settle)
        host.layoutSubtreeIfNeeded()

        let scale = 2
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)

        if let path = ProcessInfo.processInfo.environment["MELO_SNAPSHOT_DIR"] {
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name).png"))
        }
        return bitmap
    }
}
