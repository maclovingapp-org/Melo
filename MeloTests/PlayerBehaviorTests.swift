import AVFoundation
import UniformTypeIdentifiers
import XCTest
@testable import Melo

@MainActor
final class PlayerBehaviorTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MeloBehavior-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeTrack(_ name: String, seconds: Double = 5) throws -> Track {
        let url = directory.appendingPathComponent("\(name).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 48_000))!
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return Track(url: url, title: name, duration: seconds)
    }

    private func makeStore(_ names: [String]) throws -> PlayerStore {
        let store = PlayerStore()
        store.isShuffleEnabled = false
        store.repeatMode = .off
        store.isMuted = true
        store.tracks = try names.map { try makeTrack($0) }
        return store
    }

    private func wait(_ seconds: Double = 5, until condition: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 50) where !condition() { try await Task.sleep(for: .milliseconds(20)) }
    }

    func testPlayWorksAgainAfterTheQueueEnds() async throws {
        let store = try makeStore([])
        store.tracks = [try makeTrack("short", seconds: 0.5)]
        store.playTrack(at: 0)
        try await wait { !store.isPlaying }
        XCTAssertFalse(store.isPlaying)
        XCTAssertEqual(store.currentTime, 0)
        XCTAssertEqual(store.spectrum, SpectrumAnalyzer.silence)

        store.togglePlayPause()
        try await wait { store.currentTime > 0.1 }
        XCTAssertGreaterThan(store.currentTime, 0.1, "the track plays from the start again")
        store.stop()
    }

    func testMissingFilesAreSkipped() throws {
        let store = try makeStore(["a", "b", "c"])
        store.playTrack(at: 0)
        try FileManager.default.removeItem(at: store.tracks[1].url)
        store.handleTrackFinished()
        XCTAssertEqual(store.currentTrack?.title, "c")
        store.handleTrackFinished()
        XCTAssertFalse(store.isPlaying)
    }

    func testShuffleWithRepeatPlaysEveryTrackBeforeRepeating() throws {
        let store = try makeStore(["a", "b", "c", "d"])
        store.repeatMode = .all
        store.playTrack(at: 0)
        store.isShuffleEnabled = true
        for _ in 0..<5 {
            var round: [UUID] = []
            for _ in 0..<4 {
                let previous = store.currentTrackID
                round.append(try XCTUnwrap(previous))
                store.handleTrackFinished()
                XCTAssertNotEqual(store.currentTrackID, previous, "no track plays twice in a row")
            }
            XCTAssertEqual(Set(round).count, 4)
        }
        store.stop()
    }

    func testPlayNextIsRespectedWhileShuffling() throws {
        let store = try makeStore(["a", "b", "c", "d", "e", "f"])
        store.playTrack(at: 0)
        store.isShuffleEnabled = true
        let wanted = store.tracks[4]
        store.playNext(wanted)
        store.nextTrack()
        XCTAssertEqual(store.currentTrackID, wanted.id)
        store.stop()
    }

    func testUndoingARemovalKeepsThePlaybackPosition() throws {
        let store = try makeStore(["a", "b", "c"])
        store.playTrack(at: 0)
        store.removeTrack(store.tracks[2])
        store.currentTime = 3
        store.undoLastQueueAction()
        XCTAssertEqual(store.tracks.count, 3)
        XCTAssertEqual(store.currentTime, 3)
        XCTAssertTrue(store.isPlaying)
        store.stop()
    }

    func testTracksOnADisconnectedDriveAreKept() {
        XCTAssertTrue(PlayerStore.isOnMissingVolume(URL(fileURLWithPath: "/Volumes/No Such Drive \(UUID())/song.mp3")))
        XCTAssertFalse(PlayerStore.isOnMissingVolume(directory.appendingPathComponent("gone.mp3")))
    }

    func testSettingsAreSavedBeforeQuitting() {
        let store = PlayerStore()
        store.showRemainingTime = false
        store.volume = 0.31
        store.saveBeforeQuitting()
        let reopened = PlayerStore()
        XCTAssertFalse(reopened.showRemainingTime)
        XCTAssertEqual(reopened.volume, 0.31, accuracy: 0.001)
        reopened.showRemainingTime = true
        reopened.volume = 0.85
        reopened.saveBeforeQuitting()
    }

    // MARK: - Settings

    func testSettingsSearch() {
        XCTAssertEqual(SettingsItem.matching("mp3").map(\.category), [.files])
        XCTAssertEqual(SettingsItem.matching("LOOP").map(\.title), ["Repeat"])
        XCTAssertTrue(SettingsItem.matching("zzz").isEmpty)
        XCTAssertTrue(SettingsItem.matching("  ").isEmpty)
    }

    func testDefaultPlayerFileTypes() throws {
        let audio = try XCTUnwrap(DefaultPlayer.types[.audio]), video = try XCTUnwrap(DefaultPlayer.types[.video])
        for ext in ["mp3", "flac", "wav", "m4a", "mid", "ape", "dsf", "m3u"] {
            XCTAssertTrue(audio.contains(try XCTUnwrap(UTType(filenameExtension: ext))), ext)
        }
        for ext in ["mp4", "mov", "mkv"] { XCTAssertTrue(video.contains(try XCTUnwrap(UTType(filenameExtension: ext))), ext) }
        for ext in DefaultPlayer.leftAlone {
            guard let type = UTType(filenameExtension: ext) else { continue }
            XCTAssertFalse(audio.contains(type) || video.contains(type), ext)
        }
        XCTAssertTrue(Set(audio).isDisjoint(with: video))
        XCTAssertFalse((audio + video).contains { $0.conforms(to: .sourceCode) || $0.conforms(to: .image) })
    }

    func testClaimingAndRestoringFileTypes() async throws {
        let suite = "MeloDefaultPlayer-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let melo = directory!, other = URL(fileURLWithPath: "/System/Applications/Music.app")
        let refused = try XCTUnwrap(DefaultPlayer.types[.video]?.first)
        var handlers: [UTType: URL] = [:]
        let system = DefaultPlayer.System(
            handler: { handlers[$0] ?? other },
            setHandler: { app, type in
                if type == refused { throw CocoaError(.fileWriteNoPermission) }
                handlers[type] = app
            }
        )
        let player = DefaultPlayer(system: system, defaults: defaults, appURL: melo, bundleID: "test.melo")
        player.refresh()
        XCTAssertFalse(player.isDefault(for: .audio))
        XCTAssertFalse(player.canRestore)

        await player.claim([.audio])
        XCTAssertTrue(player.isDefault(for: .audio))
        XCTAssertEqual(player.claimed[.video], 0)
        await player.claim([.audio, .video])
        XCTAssertFalse(player.isDefault(for: .video), "one refused type is reported, not hidden")
        XCTAssertTrue(player.message?.contains("1 of") == true)

        XCTAssertTrue(player.canRestore)
        await player.restorePrevious()
        XCTAssertEqual(player.claimed[.audio], 0)
        XCTAssertEqual(player.claimed[.video], 0)
        XCTAssertFalse(player.canRestore)
        XCTAssertTrue(handlers.values.allSatisfy { $0.path == other.path })
    }
}
