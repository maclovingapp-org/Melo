import Foundation

struct Track: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    let url: URL
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var codecName: String
    var bitrateKbps: Int
    var bitDepth: Int
    var sampleRateHz: Int
    var channels: Int
    var channelDescription: String
    var isLossless: Bool
    var isMP3Pro: Bool
    var hasArtwork: Bool

    init(
        id: UUID = UUID(),
        url: URL,
        title: String,
        artist: String = "",
        album: String = "",
        duration: TimeInterval = 0,
        codecName: String = "AUDIO",
        bitrateKbps: Int = 0,
        bitDepth: Int = 0,
        sampleRateHz: Int = 44100,
        channels: Int = 2,
        channelDescription: String = "Stereo",
        isLossless: Bool = false,
        isMP3Pro: Bool = false,
        hasArtwork: Bool = false
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.codecName = codecName
        self.bitrateKbps = bitrateKbps
        self.bitDepth = bitDepth
        self.sampleRateHz = sampleRateHz
        self.channels = channels
        self.channelDescription = channelDescription
        self.isLossless = isLossless
        self.isMP3Pro = isMP3Pro
        self.hasArtwork = hasArtwork
    }

    /// Formats technical specs array matching VOX header:
    /// e.g. ["FLAC", "951 kbps", "16 bit", "44.1 kHz", "Stereo"]
    /// or   ["WebM", "118 kbps", "44.1 kHz", "Stereo"]
    var techSpecSegments: [String] {
        var parts: [String] = []
        if !codecName.isEmpty {
            parts.append(codecName)
        }
        if bitrateKbps > 0 {
            parts.append("\(bitrateKbps) kbps")
        }
        if bitDepth > 0 {
            parts.append("\(bitDepth) bit")
        }
        if sampleRateHz > 0 {
            parts.append(Self.formatSampleRate(sampleRateHz))
        }
        if !channelDescription.isEmpty {
            parts.append(channelDescription)
        }
        return parts
    }

    var formattedDuration: String {
        Self.formatTime(duration)
    }

    static func formatSampleRate(_ hz: Int) -> String {
        if hz >= 1_000_000 {
            let mhz = Double(hz) / 1_000_000.0
            return String(format: "%.1f MHz", mhz)
        }
        let khz = Double(hz) / 1000.0
        if hz % 1000 == 0 {
            return "\(hz / 1000) kHz"
        }
        return String(format: "%.1f kHz", khz)
    }

    static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// Deck counter style: h.mm.ss, e.g. "0.03.27".
    static func formatDeckTime(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        return String(format: "%d.%02d.%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    /// Sample rate and bit depth as printed on the display, e.g. "96/24" or "44.1".
    var rateAndDepthLabel: String {
        guard sampleRateHz > 0 else { return "" }
        let khz = Double(sampleRateHz) / 1000
        let rate = sampleRateHz % 1000 == 0 ? "\(sampleRateHz / 1000)" : String(format: "%.1f", khz)
        return bitDepth > 0 ? "\(rate)/\(bitDepth)" : "\(rate) KHZ"
    }

    /// Fast C-level FFmpeg probe (or native MIDI probe) for a local audio URL.
    nonisolated static func probe(url: URL) -> Track? {
        // A playlist can name anything. Reading a device or a pipe may never end.
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        if MIDIFileSupport.isMIDIFile(url) {
            return MIDIFileSupport.probe(url: url)
        }
        var meta = MeloAudioMetadata()
        let ok = url.path.withCString { cPath in
            melo_probe_file(cPath, &meta)
        }
        guard ok else { return nil }

        let rawTitle = withUnsafePointer(to: meta.title) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 512) { String(cString: $0) }
        }.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawArtist = withUnsafePointer(to: meta.artist) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 512) { String(cString: $0) }
        }.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawAlbum = withUnsafePointer(to: meta.album) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 512) { String(cString: $0) }
        }.trimmingCharacters(in: .whitespacesAndNewlines)

        let codecName = withUnsafePointer(to: meta.codec_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
        }

        let channelDesc = withUnsafePointer(to: meta.channel_layout) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
        }

        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let finalTitle = rawTitle.isEmpty ? fallbackTitle : rawTitle

        return Track(
            url: url,
            title: finalTitle,
            artist: rawArtist,
            album: rawAlbum,
            duration: max(0, meta.duration_seconds),
            codecName: codecName.isEmpty ? url.pathExtension.uppercased() : codecName,
            bitrateKbps: Int(meta.bitrate_bps / 1000),
            bitDepth: Int(meta.bit_depth),
            sampleRateHz: Int(meta.sample_rate),
            channels: Int(meta.channels),
            channelDescription: channelDesc.isEmpty ? "Stereo" : channelDesc,
            isLossless: meta.is_lossless,
            isMP3Pro: meta.is_mp3pro,
            hasArtwork: meta.has_artwork
        )
    }

    nonisolated static func extractArtworkData(for url: URL) -> Data? {
        if MIDIFileSupport.isMIDIFile(url) {
            return nil
        }
        var art = MeloArtwork(data: nil, size: 0)
        let ok = url.path.withCString { cPath in
            melo_extract_artwork(cPath, &art)
        }
        guard ok, let ptr = art.data, art.size > 0 else {
            melo_artwork_free(&art)
            return nil
        }
        let data = Data(bytes: ptr, count: art.size)
        melo_artwork_free(&art)
        return data
    }
}
