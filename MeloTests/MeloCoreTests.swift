import XCTest
import AVFoundation
import AudioToolbox
@testable import Melo

final class MeloCoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        melo_ffmpeg_init()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeloTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    /// Generates a real 1.5s stereo 440Hz/554Hz sine WAV file on disk using AVAudioFile.
    private func createSampleWAV(named name: String, durationSeconds: Double = 1.5, sampleRate: Double = 44100) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frameCount = AVAudioFrameCount(durationSeconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            left[i] = Float(sin(2.0 * .pi * 440.0 * t) * 0.4)
            right[i] = Float(sin(2.0 * .pi * 554.37 * t) * 0.4)
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
        return url
    }

    /// Uses macOS built-in `afconvert` to transcode WAV into FLAC, ALAC/M4A, AAC/M4A, AIFF, CAF.
    private func afconvert(input: URL, output: URL, formatFlags: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        proc.arguments = formatFlags + [input.path, output.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "afconvert failed for \(output.lastPathComponent)")
    }

    func testProbeAndDecodeMultiFormatAudio() throws {
        let wavURL = try createSampleWAV(named: "tone.wav", durationSeconds: 1.5, sampleRate: 44100)

        let aiffURL = tempDir.appendingPathComponent("tone.aiff")
        try afconvert(input: wavURL, output: aiffURL, formatFlags: ["-f", "AIFF", "-d", "BEI16"])

        let alacURL = tempDir.appendingPathComponent("tone_alac.m4a")
        try afconvert(input: wavURL, output: alacURL, formatFlags: ["-f", "m4af", "-d", "alac"])

        let aacURL = tempDir.appendingPathComponent("tone_aac.m4a")
        try afconvert(input: wavURL, output: aacURL, formatFlags: ["-f", "m4af", "-d", "aac", "-b", "128000"])

        let flacURL = tempDir.appendingPathComponent("tone.flac")
        try afconvert(input: wavURL, output: flacURL, formatFlags: ["-f", "flac", "-d", "flac"])

        let cases: [(URL, String, Bool)] = [
            (wavURL, "WAV", true),
            (aiffURL, "AIFF", true),
            (alacURL, "ALAC", true),
            (aacURL, "AAC", false),
            (flacURL, "FLAC", true)
        ]

        for (url, expectedCodec, expectedLossless) in cases {
            let track = try XCTUnwrap(Track.probe(url: url), "Failed to probe \(url.lastPathComponent)")
            XCTAssertEqual(track.codecName, expectedCodec)
            XCTAssertEqual(track.isLossless, expectedLossless)
            XCTAssertEqual(track.sampleRateHz, 44100)
            XCTAssertEqual(track.channels, 2)
            XCTAssertEqual(track.duration, 1.5, accuracy: 0.15)

            // Verify real PCM streaming decode + non-zero signal energy + seek
            var errBuf = [CChar](repeating: 0, count: 256)
            let dec = url.path.withCString { melo_decoder_open($0, 48_000, &errBuf, errBuf.count) }
            XCTAssertNotNil(dec, "Decoder failed for \(url.lastPathComponent): \(String(cString: errBuf))")
            guard let dec else { continue }
            defer { melo_decoder_close(dec) }

            var left = [Float](repeating: 0, count: 4096)
            var right = [Float](repeating: 0, count: 4096)
            var totalFrames: Int32 = 0
            var maxAbsSample: Float = 0

            while true {
                let n = melo_decoder_read_planar_f32(dec, &left, &right, 4096)
                if n <= 0 { break }
                totalFrames += n
                for i in 0..<Int(n) {
                    maxAbsSample = max(maxAbsSample, abs(left[i]), abs(right[i]))
                }
            }

            // 1.5s at 48kHz = ~72,000 frames
            XCTAssertGreaterThan(totalFrames, 60_000, "Too few frames decoded for \(expectedCodec)")
            XCTAssertGreaterThan(maxAbsSample, 0.15, "Decoded PCM was silent for \(expectedCodec)")

            // Seek to 0.75s and read remaining frames (~36,000 frames)
            var actualSeek: Double = 0
            XCTAssertTrue(melo_decoder_seek(dec, 0.75, &actualSeek))
            var postSeekFrames: Int32 = 0
            while true {
                let n = melo_decoder_read_planar_f32(dec, &left, &right, 4096)
                if n <= 0 { break }
                postSeekFrames += n
            }
            XCTAssertGreaterThan(postSeekFrames, 20_000, "Post-seek decode too short for \(expectedCodec)")
            XCTAssertLessThan(postSeekFrames, totalFrames, "Seek did not advance position for \(expectedCodec)")
        }
    }

    func testTechSpecFormattingMatchesVOXStyle() {
        let flacTrack = Track(
            url: URL(fileURLWithPath: "/tmp/a.flac"),
            title: "A Sky Full of Stars",
            artist: "Coldplay",
            duration: 268,
            codecName: "FLAC",
            bitrateKbps: 951,
            bitDepth: 16,
            sampleRateHz: 44100,
            channels: 2,
            channelDescription: "Stereo",
            isLossless: true
        )
        XCTAssertEqual(flacTrack.techSpecSegments, ["FLAC", "951 kbps", "16 bit", "44.1 kHz", "Stereo"])

        let webmTrack = Track(
            url: URL(fileURLWithPath: "/tmp/b.webm"),
            title: "Clarity",
            duration: 275,
            codecName: "WebM",
            bitrateKbps: 118,
            bitDepth: 0,
            sampleRateHz: 44100,
            channels: 2,
            channelDescription: "Stereo",
            isLossless: false
        )
        XCTAssertEqual(webmTrack.techSpecSegments, ["WebM", "118 kbps", "44.1 kHz", "Stereo"])
    }

    func testM3U8AndPLSRoundTripExportImport() throws {
        let wav1 = try createSampleWAV(named: "01_First.wav", durationSeconds: 0.5)
        let wav2 = try createSampleWAV(named: "02_Second.wav", durationSeconds: 0.5)
        let t1 = try XCTUnwrap(Track.probe(url: wav1))
        let t2 = try XCTUnwrap(Track.probe(url: wav2))

        let m3uURL = tempDir.appendingPathComponent("test.m3u8")
        try PlaylistParser.exportM3U8(tracks: [t1, t2], to: m3uURL)
        let parsedM3U = PlaylistParser.parsePlaylistFile(m3uURL)
        XCTAssertEqual(parsedM3U.map(\.path), [wav1.path, wav2.path])

        let plsURL = tempDir.appendingPathComponent("test.pls")
        try PlaylistParser.exportPLS(tracks: [t1, t2], to: plsURL)
        let parsedPLS = PlaylistParser.parsePlaylistFile(plsURL)
        XCTAssertEqual(parsedPLS.map(\.path), [wav1.path, wav2.path])
    }

    func testDirectoryExpansionFindsSupportedFormatsInOrder() throws {
        let subDir = tempDir.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let f2 = try createSampleWAV(named: "Album/02.wav", durationSeconds: 0.2)
        let f1 = try createSampleWAV(named: "Album/01.wav", durationSeconds: 0.2)
        let txt = subDir.appendingPathComponent("notes.txt")
        try "ignore me".write(to: txt, atomically: true, encoding: .utf8)

        let found = PlaylistParser.expandURLs([subDir])
        XCTAssertEqual(found.map(\.lastPathComponent), [f1.lastPathComponent, f2.lastPathComponent])
    }

    func testAllMajorAudioDecodersCompiledIn() {
        let requiredDecoders = [
            "mp3", "mp3float", "mp2", "mp1",
            "wmav1", "wmav2", "wmapro", "wmalossless", "wmavoice",
            "flac", "alac", "aac", "opus", "vorbis",
            "ape", "wavpack", "tta", "tak", "shorten",
            "mpc7", "mpc8",
            "dsd_lsbf", "dsd_msbf", "dsd_lsbf_planar", "dsd_msbf_planar",
            "ac3", "eac3", "dca", "truehd", "mlp",
            "amrnb", "amrwb", "atrac3", "atrac3plus", "real_144", "real_288",
            "pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le", "pcm_s16be",
            "speex", "sbc", "aptx", "aptx_hd", "g722", "g726", "g729", "ilbc", "gsm", "gsm_ms", "qcelp", "evrc", "dss_sp",
            "cook", "sipr", "ralf", "twinvq", "qoa", "bonk", "osq", "rka", "dst", "als", "hca", "8svx_exp", "8svx_fib",
            "adpcm_adx", "adpcm_afc", "adpcm_dtk", "adpcm_ima_dat4", "adpcm_ima_wav", "adpcm_ms", "adpcm_mtaf", "adpcm_psx",
            "adpcm_thp", "adpcm_thp_le", "adpcm_yamaha", "xma2"
        ]
        for name in requiredDecoders {
            let available = name.withCString { melo_has_decoder($0) }
            XCTAssertTrue(available, "Expected audio decoder '\(name)' to be compiled into Melo")
        }
    }

    /// Melo opens any file outside a sandbox, so what it doesn't need to play sound isn't built in.
    func testOnlyAudioIsBuiltIn() throws {
        for name in ["h264", "hevc", "mjpeg", "png", "jpeg2000", "exr", "magicyuv", "vp9", "av1", "ass", "subrip"] {
            XCTAssertFalse(name.withCString { melo_has_decoder($0) }, name)
        }
        // Lists that point to other files don't open as music, whatever they're called.
        let song = try createSampleWAV(named: "song.wav")
        let lists = ["#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:1.5,\n\(song.path)\n#EXT-X-ENDLIST\n", "ffconcat version 1.0\nfile '\(song.path)'\n"]
        for (index, text) in lists.enumerated() {
            let url = tempDir.appendingPathComponent("list\(index).mp3")
            try text.write(to: url, atomically: true, encoding: .utf8)
            XCTAssertNil(Track.probe(url: url), text)
        }
    }

    @MainActor
    func testFramelessDarkWindowHasNoTitlebarGap() async throws {
        try await Task.sleep(for: .milliseconds(300))
        guard let window = NSApp.windows.first(where: { $0 is MeloWindow }) else {
            XCTFail("Expected pure borderless MeloWindow to exist")
            return
        }

        XCTAssertEqual(window.appearance?.name, .darkAqua, "Window must force darkAqua appearance")
        XCTAssertTrue(window.canBecomeKey, "Borderless MeloWindow must accept keyboard focus")
        XCTAssertTrue(window.canBecomeMain, "Borderless MeloWindow must become main window")
        XCTAssertFalse(window.styleMask.contains(.titled), "Window must not carry .titled style mask")

        if let themeFrame = window.contentView?.superview {
            for sub in themeFrame.subviews {
                XCTAssertFalse(
                    NSStringFromClass(type(of: sub)).contains("Titlebar"),
                    "No NSTitlebarContainerView should exist in borderless MeloWindow"
                )
            }
        }
        XCTAssertEqual(window.contentView?.frame.height ?? 0, window.frame.height, accuracy: 1.0)
    }

    @MainActor
    func testQueueClearAndRemoveSupportUndoAndKeyboardNavigation() {
        let t1 = Track(url: URL(fileURLWithPath: "/tmp/1.flac"), title: "First", artist: "A", duration: 180, codecName: "FLAC", isLossless: true)
        let t2 = Track(url: URL(fileURLWithPath: "/tmp/2.mp3"), title: "Second", artist: "B", duration: 200, codecName: "MP3")

        let store = PlayerStore()
        store.tracks = [t1, t2]
        store.currentTrackID = t1.id

        // Keyboard arrow navigation
        store.selectNextTrack()
        XCTAssertEqual(store.selectedTrackID, t2.id)
        store.selectPreviousTrack()
        XCTAssertEqual(store.selectedTrackID, t1.id)

        // Clear + Undo restores exact queue & current track
        store.clearPlaylist()
        XCTAssertTrue(store.tracks.isEmpty)
        XCTAssertTrue(store.canUndoQueue)
        XCTAssertTrue(store.statusCanUndo)

        store.undoLastQueueAction()
        XCTAssertEqual(store.tracks.map(\.id), [t1.id, t2.id])
        XCTAssertEqual(store.currentTrackID, t1.id)
        XCTAssertFalse(store.canUndoQueue)
    }

    func testMIDIProbeAndRIFFUnwrapAndSynthesis() throws {
        // Minimal valid Type 0 SMF: 120 BPM (500000 us/quarter), 480 TPQ, C4 note on ch0 for 1 beat (0.5s)
        var smf = Data()
        func appendBE32(_ v: UInt32, to data: inout Data) {
            var b = v.bigEndian
            data.append(Data(bytes: &b, count: 4))
        }
        func appendBE16(_ v: UInt16, to data: inout Data) {
            var b = v.bigEndian
            data.append(Data(bytes: &b, count: 2))
        }
        smf.append(contentsOf: [0x4D, 0x54, 0x68, 0x64]) // MThd
        appendBE32(6, to: &smf)
        appendBE16(0, to: &smf)
        appendBE16(1, to: &smf)
        appendBE16(480, to: &smf)
        let trackEvents: [UInt8] = [
            0x00, 0xFF, 0x03, 0x09, 0x54, 0x65, 0x73, 0x74, 0x20, 0x4D, 0x49, 0x44, 0x49, // "Test MIDI"
            0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20, // 500000 us
            0x00, 0xC0, 0x00, // Program Change ch0 Piano
            0x00, 0x90, 0x3C, 0x64, // Note On C4 vel 100
            0x83, 0x60, 0x80, 0x3C, 0x00, // Delta 480 Note Off C4
            0x00, 0xFF, 0x2F, 0x00 // End of Track
        ]
        smf.append(contentsOf: [0x4D, 0x54, 0x72, 0x6B]) // MTrk
        appendBE32(UInt32(trackEvents.count), to: &smf)
        smf.append(contentsOf: trackEvents)

        let midURL = tempDir.appendingPathComponent("melody.mid")
        try smf.write(to: midURL)

        // Also verify RIFF-MIDI (.rmi) container unwrapping
        var rmi = Data()
        rmi.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
        var riffSize = UInt32(4 + 8 + smf.count + (smf.count & 1)).littleEndian
        rmi.append(Data(bytes: &riffSize, count: 4))
        rmi.append(contentsOf: [0x52, 0x4D, 0x49, 0x44]) // RMID
        rmi.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
        var smfLenLE = UInt32(smf.count).littleEndian
        rmi.append(Data(bytes: &smfLenLE, count: 4))
        rmi.append(smf)
        if smf.count & 1 == 1 { rmi.append(0) }
        let rmiURL = tempDir.appendingPathComponent("wrapped.rmi")
        try rmi.write(to: rmiURL)

        let midiURL = tempDir.appendingPathComponent("alt.midi")
        try smf.write(to: midiURL)
        let karURL = tempDir.appendingPathComponent("karaoke.kar")
        try smf.write(to: karURL)

        for url in [midURL, midiURL, karURL, rmiURL] {
            XCTAssertTrue(PlaylistParser.isSupportedAudioFile(url))
        }
        let expanded = PlaylistParser.expandURLs([tempDir])
        XCTAssertEqual(Set(expanded.map(\.lastPathComponent)), ["melody.mid", "wrapped.rmi", "alt.midi", "karaoke.kar"])

        let midTrack = try XCTUnwrap(Track.probe(url: midURL))
        XCTAssertEqual(midTrack.codecName, "MIDI")
        XCTAssertEqual(midTrack.title, "Test MIDI")
        XCTAssertEqual(midTrack.duration, 0.5, accuracy: 0.05)
        XCTAssertEqual(midTrack.sampleRateHz, 48_000)

        let rmiTrack = try XCTUnwrap(Track.probe(url: rmiURL))
        XCTAssertEqual(rmiTrack.codecName, "MIDI")
        XCTAssertEqual(rmiTrack.title, "Test MIDI")
        XCTAssertEqual(rmiTrack.duration, 0.5, accuracy: 0.05)

        // Verify AVAudioUnitMIDIInstrument (DLSSynth) + AVAudioSequencer renders real stereo PCM offline
        let engine = AVAudioEngine()
        let dlsDesc = AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice,
            componentSubType: kAudioUnitSubType_DLSSynth,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        let synth = AVAudioUnitMIDIInstrument(audioComponentDescription: dlsDesc)
        let mixer = AVAudioMixerNode()
        let eq = AVAudioUnitEQ(numberOfBands: 10)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

        engine.attach(synth)
        engine.attach(mixer)
        engine.attach(eq)
        engine.connect(synth, to: mixer, format: fmt)
        engine.connect(mixer, to: eq, format: fmt)
        engine.connect(eq, to: engine.mainMixerNode, format: fmt)

        if let bankURL = MIDIFileSupport.defaultSoundBankURL() {
            var cfURL = bankURL as CFURL
            AudioUnitSetProperty(
                synth.audioUnit,
                kMusicDeviceProperty_SoundBankURL,
                kAudioUnitScope_Global,
                0,
                &cfURL,
                UInt32(MemoryLayout<CFURL>.size)
            )
        }

        try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        try engine.start()

        let seq = AVAudioSequencer(audioEngine: engine)
        try seq.load(from: smf, options: [])
        for track in seq.tracks {
            track.destinationAudioUnit = synth
        }
        seq.prepareToPlay()
        try seq.start()

        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096)!
        var maxAmp: Float = 0
        for _ in 0..<12 {
            let status = try engine.renderOffline(4096, to: buf)
            if status == .success, let ch = buf.floatChannelData {
                for i in 0..<Int(buf.frameLength) {
                    maxAmp = max(maxAmp, abs(ch[0][i]), abs(ch[1][i]))
                }
            }
        }
        seq.stop()
        engine.stop()
        XCTAssertGreaterThan(maxAmp, 0.01, "Expected DLSSynth to synthesize audible PCM from SMF")
    }

    func testExpandedPlaylistFormatsXSPFASXWPLCUE() throws {
        let wav1 = try createSampleWAV(named: "01 Track One.wav", durationSeconds: 0.3)
        let wav2 = try createSampleWAV(named: "02 Track Two.wav", durationSeconds: 0.3)

        // XSPF
        let xspfURL = tempDir.appendingPathComponent("list.xspf")
        let xspf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <playlist version="1" xmlns="http://xspf.org/ns/0/">
          <trackList>
            <track><location>01%20Track%20One.wav</location></track>
            <track><location>\(wav2.absoluteString)</location></track>
          </trackList>
        </playlist>
        """
        try xspf.write(to: xspfURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(PlaylistParser.parsePlaylistFile(xspfURL).map(\.path), [wav1.path, wav2.path])

        // ASX
        let asxURL = tempDir.appendingPathComponent("list.asx")
        let asx = """
        <asx version="3.0">
          <entry><ref href="01 Track One.wav" /></entry>
          <entry><ref href="02 Track Two.wav" /></entry>
        </asx>
        """
        try asx.write(to: asxURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(PlaylistParser.parsePlaylistFile(asxURL).map(\.path), [wav1.path, wav2.path])

        // WPL
        let wplURL = tempDir.appendingPathComponent("list.wpl")
        let wpl = """
        <?wpl version="1.0"?>
        <smil><body><seq>
          <media src="01 Track One.wav"/>
          <media src="02 Track Two.wav"/>
        </seq></body></smil>
        """
        try wpl.write(to: wplURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(PlaylistParser.parsePlaylistFile(wplURL).map(\.path), [wav1.path, wav2.path])

        // CUE (deduplicates multiple tracks referencing the same FILE)
        let cueURL = tempDir.appendingPathComponent("album.cue")
        let cue = """
        TITLE "Sample Album"
        FILE "01 Track One.wav" WAVE
          TRACK 01 AUDIO
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            INDEX 01 00:00:10
        FILE "02 Track Two.wav" WAVE
          TRACK 03 AUDIO
            INDEX 01 00:00:00
        """
        try cue.write(to: cueURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(PlaylistParser.parsePlaylistFile(cueURL).map(\.path), [wav1.path, wav2.path])
    }

    func testExpandedAudioExtensionsAndDecoders() {
        let newDecoders = [
            "osq", "rka", "qoa", "sbc", "aptx", "aptx_hd", "hca",
            "dss_sp", "ilbc", "twinvq", "g722", "g729",
            "cook", "ralf", "als", "bonk", "wavarc"
        ]
        for name in newDecoders {
            let available = name.withCString { melo_has_decoder($0) }
            XCTAssertTrue(available, "Expected audio decoder '\(name)' to be compiled into Melo")
        }

        let newExtensions = [
            "mid", "midi", "kar", "rmi", "smf",
            "w64", "rf64", "bwf", "wsd", "osq", "rka",
            "3gp", "3g2", "brstm", "bfstm", "hca", "vag", "fsb",
            "qoa", "sbc", "aptx", "aptxhd", "dtshd", "ec3", "ac4",
            "vqf", "xwma", "voc", "ircam", "sox", "iff", "mxf"
        ]
        for ext in newExtensions {
            let url = URL(fileURLWithPath: "/tmp/sample.\(ext)")
            XCTAssertTrue(PlaylistParser.isSupportedAudioFile(url), "Expected extension .\(ext) to be supported")
        }

        for plExt in ["m3u", "m3u8", "pls", "xspf", "asx", "wpl", "cue"] {
            let url = URL(fileURLWithPath: "/tmp/list.\(plExt)")
            XCTAssertTrue(PlaylistParser.isPlaylistFile(url), "Expected playlist extension .\(plExt) to be supported")
        }
    }
}
