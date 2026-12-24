import Foundation
import AudioToolbox

enum MIDIFileSupport {
    static let extensions: Set<String> = ["mid", "midi", "kar", "rmi", "smf"]

    nonisolated static func isMIDIFile(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func defaultSoundBankURL() -> URL? {
        let path = "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    nonisolated static func extractSMFData(from url: URL) -> Data? {
        guard let raw = try? Data(contentsOf: url), raw.count >= 14 else { return nil }
        let mthd: [UInt8] = [0x4D, 0x54, 0x68, 0x64] // "MThd"

        if raw.prefix(4).elementsEqual(mthd) {
            return raw
        }

        // RIFF-MIDI (.rmi) container: "RIFF" <size:u32le> "RMID" ... "data" <size:u32le> <MThd...>
        let riff: [UInt8] = [0x52, 0x49, 0x46, 0x46]
        let rmid: [UInt8] = [0x52, 0x4D, 0x49, 0x44]
        let dataTag: [UInt8] = [0x64, 0x61, 0x74, 0x61]
        if raw.prefix(4).elementsEqual(riff),
           raw.subdata(in: 8..<12).elementsEqual(rmid) {
            var offset = 12
            while offset + 8 <= raw.count {
                let chunkID = raw.subdata(in: offset..<(offset + 4))
                let chunkSize = Int(readUInt32LE(raw, at: offset + 4))
                let payloadStart = offset + 8
                let payloadEnd = min(raw.count, payloadStart + max(0, chunkSize))
                if chunkID.elementsEqual(dataTag), payloadEnd - payloadStart >= 14 {
                    let payload = raw.subdata(in: payloadStart..<payloadEnd)
                    if payload.prefix(4).elementsEqual(mthd) {
                        return payload
                    }
                }
                let paddedSize = chunkSize + (chunkSize & 1)
                let next = payloadStart + paddedSize
                if next <= offset { break }
                offset = next
            }
        }

        // Fallback: locate embedded "MThd" header anywhere in the file
        if let range = raw.firstRange(of: Data(mthd)) {
            return raw.subdata(in: range.lowerBound..<raw.count)
        }
        return nil
    }

    nonisolated static func probe(url: URL) -> Track? {
        guard let data = extractSMFData(from: url) else { return nil }

        var seq: MusicSequence?
        guard NewMusicSequence(&seq) == noErr, let seq else { return nil }
        defer { DisposeMusicSequence(seq) }

        guard MusicSequenceFileLoadData(seq, data as CFData, .midiType, MusicSequenceLoadFlags(rawValue: 0)) == noErr else {
            return nil
        }

        var trackCount: UInt32 = 0
        MusicSequenceGetTrackCount(seq, &trackCount)

        var maxBeats: MusicTimeStamp = 0
        for i in 0..<trackCount {
            var track: MusicTrack?
            if MusicSequenceGetIndTrack(seq, i, &track) == noErr, let track {
                var len: MusicTimeStamp = 0
                var propSize = UInt32(MemoryLayout<MusicTimeStamp>.size)
                if MusicTrackGetProperty(track, kSequenceTrackProperty_TrackLength, &len, &propSize) == noErr {
                    maxBeats = max(maxBeats, len)
                }
            }
        }

        var seconds: Float64 = 0
        MusicSequenceGetSecondsForBeats(seq, maxBeats, &seconds)

        let meta = parseFirstTrackMetadata(from: data)
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let finalTitle = meta.title.isEmpty ? fallbackTitle : meta.title

        return Track(
            url: url,
            title: finalTitle,
            artist: meta.artist,
            album: "",
            // A damaged tempo gives an endless length, which can't be saved.
            duration: seconds.isFinite && seconds < 1e8 ? max(0, seconds) : 0,
            codecName: "MIDI",
            bitrateKbps: 0,
            bitDepth: 0,
            sampleRateHz: 48_000,
            channels: 2,
            channelDescription: "Stereo",
            isLossless: false,
            isMP3Pro: false,
            hasArtwork: false
        )
    }

    nonisolated private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset]) |
        (UInt32(data[offset + 1]) << 8) |
        (UInt32(data[offset + 2]) << 16) |
        (UInt32(data[offset + 3]) << 24)
    }

    nonisolated private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
        (UInt32(data[offset + 1]) << 16) |
        (UInt32(data[offset + 2]) << 8) |
        UInt32(data[offset + 3])
    }

    nonisolated private static func readVLQ(_ data: Data, offset: inout Int, limit: Int) -> Int? {
        var value = 0
        for _ in 0..<4 {
            guard offset < limit else { return nil }
            let byte = data[offset]
            offset += 1
            value = (value << 7) | Int(byte & 0x7F)
            if (byte & 0x80) == 0 {
                return value
            }
        }
        return value
    }

    nonisolated private static func decodeText(_ bytes: Data) -> String {
        let raw = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func parseFirstTrackMetadata(from data: Data) -> (title: String, artist: String) {
        guard data.count >= 14 else { return ("", "") }
        let headerLen = Int(readUInt32BE(data, at: 4))
        let firstChunkOffset = 8 + headerLen
        guard firstChunkOffset + 8 <= data.count else { return ("", "") }
        let mtrk: [UInt8] = [0x4D, 0x54, 0x72, 0x6B] // "MTrk"
        guard data.subdata(in: firstChunkOffset..<(firstChunkOffset + 4)).elementsEqual(mtrk) else {
            return ("", "")
        }

        let trackLen = Int(readUInt32BE(data, at: firstChunkOffset + 4))
        let trackStart = firstChunkOffset + 8
        let trackEnd = min(data.count, trackStart + max(0, trackLen))
        var offset = trackStart
        var runningStatus: UInt8 = 0
        var title = ""
        var artist = ""

        while offset < trackEnd {
            guard readVLQ(data, offset: &offset, limit: trackEnd) != nil, offset < trackEnd else { break }
            let statusOrData = data[offset]

            if statusOrData == 0xFF {
                offset += 1
                guard offset < trackEnd else { break }
                let metaType = data[offset]
                offset += 1
                guard let len = readVLQ(data, offset: &offset, limit: trackEnd),
                      len >= 0, offset + len <= trackEnd else { break }
                let payload = data.subdata(in: offset..<(offset + len))
                offset += len

                if metaType == 0x03 && title.isEmpty {
                    let candidate = decodeText(payload)
                    if !candidate.isEmpty && candidate.lowercased() != "untitled" {
                        title = candidate
                    }
                } else if metaType == 0x02 && artist.isEmpty {
                    artist = decodeText(payload)
                } else if metaType == 0x2F {
                    break
                }
                runningStatus = 0
            } else if statusOrData == 0xF0 || statusOrData == 0xF7 {
                offset += 1
                guard let len = readVLQ(data, offset: &offset, limit: trackEnd),
                      len >= 0, offset + len <= trackEnd else { break }
                offset += len
                runningStatus = 0
            } else {
                let status: UInt8
                if (statusOrData & 0x80) != 0 {
                    status = statusOrData
                    runningStatus = status
                    offset += 1
                } else if runningStatus != 0 {
                    status = runningStatus
                } else {
                    break
                }
                let highNibble = status & 0xF0
                let dataBytes = (highNibble == 0xC0 || highNibble == 0xD0) ? 1 : 2
                guard offset + dataBytes <= trackEnd else { break }
                offset += dataBytes
            }
        }

        return (title, artist)
    }
}
