import AVFoundation
import MediaPlayer
import XCTest
@testable import Melo

/// Damaged files, odd playlists, and the audio engine without a sound device.
@MainActor
final class StressTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        melo_ffmpeg_init()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MeloStress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func recording(_ name: String, seconds: Double = 1, rate: Double = 48_000, settings: [String: Any]? = nil,
                           _ sample: (Int) -> Float = { Float(sin(Double($0) * 0.05) * 0.4) }) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 { for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][i] = sample(i) } }
        try AVAudioFile(forWriting: url, settings: settings ?? format.settings).write(from: buffer)
        return url
    }

    /// Everything the decoder gives for a file, or nil when it doesn't open. Stops after `limit` frames.
    private func decode(_ url: URL, limit: Int = 2_000_000) -> [Float]? {
        guard let decoder = url.path.withCString({ melo_decoder_open($0, 48_000, nil, 0) }) else { return nil }
        defer { melo_decoder_close(decoder) }
        var all: [Float] = [], left = [Float](repeating: 0, count: 4096), right = left
        while all.count < limit {
            let count = Int(melo_decoder_read_planar_f32(decoder, &left, &right, 4096))
            guard count > 0 else { break }
            all += left[..<count]
        }
        var actual = 0.0
        _ = melo_decoder_seek(decoder, 0.2, &actual)
        _ = melo_decoder_seek(decoder, .nan, &actual)
        _ = melo_decoder_read_planar_f32(decoder, &left, &right, 4096)
        return all
    }

    /// One value that isn't a number silenced the equalizer until the app was opened again.
    func testDamagedFloatFilesStayPlayable() throws {
        let url = try recording("damaged.wav") { [100: .nan, 5_000: .infinity, 9_000: -3e38][$0] ?? 0.25 }
        let samples = try XCTUnwrap(decode(url))
        XCTAssertEqual(samples.count, 48_000, accuracy: 100)
        XCTAssertTrue(samples.allSatisfy { abs($0) <= 8 })
        XCTAssertEqual(samples[20_000], 0.25, accuracy: 0.001)
    }

    func testDamagedFilesNeverCrash() throws {
        let formats: [(String, [String: Any])] = [
            ("wav", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16]),
            ("aiff", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: true]),
            ("flac", [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2]),
            ("m4a", [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2]),
            ("caf", [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2])
        ]
        for (name, settings) in formats {
            let good = try Data(contentsOf: recording("good.\(name)", seconds: 0.4, rate: 44_100, settings: settings))
            for round in 0..<60 {
                var bytes = good
                // Half of the rounds damage the headers, the others anything.
                let range = round.isMultiple(of: 2) ? min(400, bytes.count) : bytes.count
                for _ in 0...(round % 8) { bytes[Int.random(in: 0..<range)] = .random(in: 0...255) }
                if round % 9 == 0 { bytes = bytes.prefix(Int.random(in: 0..<bytes.count)) }
                let bad = directory.appendingPathComponent("bad.\(name)")
                try bytes.write(to: bad)
                if let track = Track.probe(url: bad) {
                    XCTAssertTrue(track.duration.isFinite && track.duration < 1e8)
                    _ = track.formattedDuration
                }
                XCTAssertTrue(decode(bad)?.allSatisfy { abs($0) <= 8 } ?? true)
            }
        }
    }

    func testDamagedMIDIFilesNeverCrash() throws {
        var good: [UInt8] = Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 1, 0xE0] + Array("MTrk".utf8) + [0, 0, 0, 31]
        good += [0, 0xFF, 0x03, 4, 0x54, 0x65, 0x73, 0x74, 0, 0xFF, 0x51, 3, 7, 0xA1, 0x20, 0, 0x90, 60, 100, 0x83, 0x60, 0x80, 60, 0, 0, 0xFF, 0x2F, 0]
        for round in 0..<400 {
            var bytes = good
            for _ in 0...(round % 4) { bytes[Int.random(in: 8..<bytes.count)] = .random(in: 0...255) }
            let url = directory.appendingPathComponent("bad.mid")
            try Data(bytes).write(to: url)
            guard let track = Track.probe(url: url) else { continue }
            XCTAssertTrue(track.duration.isFinite && track.duration < 1e8)
            XCTAssertNoThrow(try JSONEncoder().encode(track))
        }
    }

    // MARK: Playlists

    func testPlaylistsCannotNameDevicesPipesOrOtherFiles() throws {
        let pipe = directory.appendingPathComponent("pipe.mp3")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        for path in ["/dev/zero", pipe.path, directory.path] { XCTAssertNil(Track.probe(url: URL(fileURLWithPath: path)), path) }

        // An XML playlist must not pull in another file.
        let song = try recording("song.wav")
        let secret = directory.appendingPathComponent("secret.txt")
        try song.path.write(to: secret, atomically: true, encoding: .utf8)
        let playlist = directory.appendingPathComponent("list.xspf")
        try """
        <?xml version="1.0"?><!DOCTYPE p [<!ENTITY x SYSTEM "\(secret.absoluteString)">]>
        <playlist><trackList><track><location>&x;</location></track></trackList></playlist>
        """.write(to: playlist, atomically: true, encoding: .utf8)
        XCTAssertTrue(PlaylistParser.parsePlaylistFile(playlist).isEmpty)
    }

    func testLineBreaksInTagsStayOutOfPlaylists() throws {
        let song = try recording("song.wav"), other = try recording("other.wav")
        let track = Track(url: song, title: "One\n\(other.path)\nTwo", artist: "A\r\nB", duration: 1)
        for (name, export) in [("a.m3u8", PlaylistParser.exportM3U8), ("a.pls", PlaylistParser.exportPLS)] {
            let url = directory.appendingPathComponent(name)
            try export([track], url)
            XCTAssertEqual(PlaylistParser.parsePlaylistFile(url).map(\.path), [song.path], name)
        }
    }

    // MARK: Pictures

    /// An AIFF file with a picture in an ID3 tag.
    private func recordingWithPicture(pixels: Int) throws -> URL {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: true]
        let url = try recording("cover.aiff", settings: settings)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        func big(_ value: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(value >> $0 & 0xFF) } }
        func synchsafe(_ value: Int) -> [UInt8] { [21, 14, 7, 0].map { UInt8(value >> $0 & 0x7F) } }
        let picture = [0] + Array("image/png".utf8) + [0, 3, 0] + [UInt8](png)
        let frame = Array("APIC".utf8) + big(picture.count) + [0, 0] + picture
        var tag = Array("ID3".utf8) + [3, 0, 0] + synchsafe(frame.count) + frame
        let count = tag.count
        if !count.isMultiple(of: 2) { tag.append(0) }
        var file = try Data(contentsOf: url)
        file += Data(Array("ID3 ".utf8) + big(count) + tag)
        file.replaceSubrange(4..<8, with: big(file.count - 8))
        try file.write(to: url)
        return url
    }

    func testCoversAreMadeSmaller() throws {
        let url = try recordingWithPicture(pixels: 3_000)
        XCTAssertEqual(Track.probe(url: url)?.hasArtwork, true)
        let image = try XCTUnwrap(PlayerStore.readArtwork(url))
        XCTAssertEqual(image.size.width, 800)
        XCTAssertNil(PlayerStore.readArtwork(try recording("plain.wav")))
    }

    /// Now Playing asks for the picture on its own thread, which stopped the app.
    func testArtworkCanBeReadOnAnyThread() async {
        struct Box: @unchecked Sendable { let artwork: MPMediaItemArtwork }
        let box = Box(artwork: NowPlayingManager.artwork(NSImage(size: NSSize(width: 10, height: 10))))
        let found = await Task.detached { box.artwork.image(at: NSSize(width: 10, height: 10)) != nil }.value
        XCTAssertTrue(found)
    }

    // MARK: Engine

    private func wait(_ seconds: Double = 6, until condition: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 50) where !condition() { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Paused, the engine lets the audio device go, and plays on from the same place.
    func testPausingLetsTheDeviceGo() async throws {
        let engine = AudioEngine(offline: true)
        engine.loadAndPlay(url: try recording("long.wav", seconds: 20))
        try await wait { engine.currentTime() > 0.4 }
        XCTAssertTrue(engine.isHoldingAudioDevice)
        engine.pause()
        try await wait { !engine.isHoldingAudioDevice }
        XCTAssertFalse(engine.isHoldingAudioDevice)
        _ = engine.currentTime()
        try await Task.sleep(for: .milliseconds(50))
        let paused = engine.currentTime()
        XCTAssertGreaterThan(paused, 0.3)
        engine.play()
        try await wait { engine.currentTime() > paused + 0.2 }
        let later = engine.currentTime()
        XCTAssertGreaterThan(later, paused + 0.15)
        XCTAssertLessThan(later, paused + 2, "it plays on from where it was")

        engine.seek(to: 10)
        XCTAssertEqual(engine.currentTime(), 10, "a new position shows at once")
        try await wait { engine.currentTime() > 10.1 }
        XCTAssertGreaterThan(engine.currentTime(), 10.1)
        engine.stop()
        XCTAssertEqual(engine.currentTime(), 0)
        try await wait { !engine.isHoldingAudioDevice }
        XCTAssertFalse(engine.isHoldingAudioDevice)
    }

    /// Notes at the very start of a MIDI file used to stay silent.
    func testTheFirstNoteOfAMIDIFileSounds() async throws {
        let url = directory.appendingPathComponent("first.mid")
        let track: [UInt8] = [0, 0xC2, 48, 0, 0x92, 60, 110, 0x8F, 0, 0x82, 60, 0, 0, 0xFF, 0x2F, 0]
        try Data(Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 1, 0xE0] + Array("MTrk".utf8) + [0, 0, 0, UInt8(track.count)] + track).write(to: url)
        let engine = AudioEngine(offline: true)
        engine.loadAndPlay(url: url)
        try await wait(3) { engine.currentAudioLevels().peak > 0.1 }
        XCTAssertGreaterThan(engine.currentAudioLevels().peak, 0.1)
        engine.stop()
    }

    /// A song that's loaded but not played doesn't open the audio device.
    func testLoadingDoesNotOpenTheDevice() async throws {
        let engine = AudioEngine(offline: true)
        engine.loadAndPlay(url: try recording("ready.wav", seconds: 5), startTime: 2, autoPlay: false)
        XCTAssertFalse(engine.isHoldingAudioDevice)
        engine.play()
        try await wait { engine.currentTime() > 2.2 }
        XCTAssertGreaterThan(engine.currentTime(), 2.2)
        engine.stop()
    }

    // MARK: Saved queue

    /// A queue file that can't be read is kept, not written over.
    func testDamagedStateIsKept() throws {
        let url = PlayerStore.stateFileURL
        let folder = url.deletingLastPathComponent()
        let before = try? Data(contentsOf: url)
        defer { if let before { try? before.write(to: url) } }
        let damaged = Data("{\"tracks\": [ my collections".utf8)
        try damaged.write(to: url)
        let store = PlayerStore()
        store.volume = 0.5
        store.saveBeforeQuitting()
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("state-damaged-") }
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [damaged])
        kept.forEach { try? FileManager.default.removeItem(at: $0) }
    }
}
