import Foundation

enum PlaylistParser {
    /// All supported audio, MIDI & audio-carrying container extensions.
    static let audioExtensions: Set<String> = [
        // MIDI (native Apple DLSSynth / General MIDI)
        "mid", "midi", "kar", "rmi", "smf",
        // Lossy mainstream, mobile, broadcast, speech & legacy
        "mp3", "mp2", "mp1", "mp3pro",
        "wma", "asf", "xwma",
        "aac", "m4a", "m4b", "m4p", "m4r", "mp4a", "adts", "loas", "latm",
        "ogg", "oga", "ogx", "opus", "spx",
        "webm", "mka",
        "mpc", "mp+", "mpp",
        "ac3", "eac3", "ec3", "ac4", "dts", "dtshd", "dtsma",
        "3gp", "3g2", "3ga", "m4v", "f4a", "f4b", "f4v",
        "sbc", "aptx", "aptxhd",
        "amr", "awb", "g722", "g726", "g729", "ilbc", "qcp", "dss",
        "ra", "rm", "rmvb", "ram", "gsm", "adx", "at3", "aa3", "oma",
        "aa", "aax", "vqf", "qoa", "bonk",
        // Lossless, Hi-Res & Studio PCM containers
        "flac", "alac", "wav", "wave", "w64", "rf64", "bwf",
        "aif", "aiff", "aifc", "caf",
        "ape", "wv", "tta", "tak", "shn", "mlp", "thd",
        "dsf", "dff", "wsd",
        "osq", "rka",
        "au", "snd", "pcm", "raw", "voc", "ircam", "sf", "pvf", "sox",
        "nist", "sph", "iff", "8svx", "svx", "avr",
        // Game & console audio
        "brstm", "bfstm", "bcstm", "hca", "vag", "xvag", "svag", "vpk",
        "fsb", "ast", "afc", "rsd", "xa", "ads", "adp", "genh",
        "msf", "mtaf", "musx", "scd", "thp",
        // Video containers (Melo plays their audio streams seamlessly)
        "mp4", "mkv", "mov", "avi", "flv", "ogv", "ts", "m2ts", "mts",
        "wmv", "mpg", "mpeg", "mpe", "vob", "mxf", "nut", "divx", "wtv"
    ]

    static let playlistExtensions: Set<String> = ["m3u", "m3u8", "pls", "xspf", "asx", "wpl", "cue"]

    static func isSupportedAudioFile(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    static func isPlaylistFile(_ url: URL) -> Bool {
        playlistExtensions.contains(url.pathExtension.lowercased())
    }

    /// Expands mixed URLs (files, folders, and M3U/M3U8/PLS playlists) into ordered audio file URLs.
    nonisolated static func expandURLs(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        let fm = FileManager.default

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey, .isHiddenKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    var folderFiles: [URL] = []
                    for case let fileURL as URL in enumerator {
                        if isSupportedAudioFile(fileURL) {
                            folderFiles.append(fileURL)
                        }
                    }
                    folderFiles.sort {
                        $0.path.localizedStandardCompare($1.path) == .orderedAscending
                    }
                    result.append(contentsOf: folderFiles)
                }
            } else if isPlaylistFile(url) {
                result.append(contentsOf: parsePlaylistFile(url))
            } else if isSupportedAudioFile(url) {
                result.append(url)
            }
        }
        return result
    }

    /// Parses M3U, M3U8, PLS, XSPF, ASX, WPL, or CUE playlist files into resolved local file URLs.
    nonisolated static func parsePlaylistFile(_ url: URL) -> [URL] {
        // Real playlists are far smaller.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size < 32_000_000, let content = (try? String(contentsOf: url, encoding: .utf8))
            ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
            return []
        }

        let ext = url.pathExtension.lowercased()
        let baseDir = url.deletingLastPathComponent()

        switch ext {
        case "pls":
            return parsePLS(content: content, baseDir: baseDir)
        case "xspf":
            return parseXSPF(content: content, baseDir: baseDir)
        case "asx", "wpl":
            return parseASXOrWPL(content: content, baseDir: baseDir)
        case "cue":
            return parseCUE(content: content, baseDir: baseDir)
        default:
            return parseM3U(content: content, baseDir: baseDir)
        }
    }

    nonisolated private static func parseM3U(content: String, baseDir: URL) -> [URL] {
        var urls: [URL] = []
        let lines = content.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let resolved = resolveEntry(line, baseDir: baseDir) {
                urls.append(resolved)
            }
        }
        return urls
    }

    nonisolated private static func parsePLS(content: String, baseDir: URL) -> [URL] {
        var entries: [(Int, URL)] = []
        let lines = content.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.lowercased().hasPrefix("file"),
                  let eqIdx = line.firstIndex(of: "=") else { continue }
            let keyPart = line[line.index(line.startIndex, offsetBy: 4)..<eqIdx]
            let index = Int(keyPart) ?? Int.max
            let value = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let resolved = resolveEntry(value, baseDir: baseDir) {
                entries.append((index, resolved))
            }
        }
        entries.sort { $0.0 < $1.0 }
        return entries.map(\.1)
    }

    nonisolated private static func parseXSPF(content: String, baseDir: URL) -> [URL] {
        if let doc = try? XMLDocument(xmlString: content, options: [.nodeLoadExternalEntitiesNever]),
           let nodes = try? doc.nodes(forXPath: "//*[local-name()='location']") {
            var urls: [URL] = []
            for node in nodes {
                let raw = (node.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty, let resolved = resolveEntry(raw, baseDir: baseDir) {
                    urls.append(resolved)
                }
            }
            if !urls.isEmpty {
                return urls
            }
        }

        // Lenient fallback for malformed XSPF XML
        guard let regex = try? NSRegularExpression(pattern: #"<location[^>]*>(.*?)</location>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = content as NSString
        let matches = regex.matches(in: content, range: NSRange(location: 0, length: ns.length))
        var urls: [URL] = []
        for match in matches where match.numberOfRanges > 1 {
            let raw = decodeXMLEntities(ns.substring(with: match.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty, let resolved = resolveEntry(raw, baseDir: baseDir) {
                urls.append(resolved)
            }
        }
        return urls
    }

    nonisolated private static func parseASXOrWPL(content: String, baseDir: URL) -> [URL] {
        // Matches ASX <ref href="..."/> and WPL <media src="..."/> (handles single/double quotes and case)
        guard let regex = try? NSRegularExpression(
            pattern: #"<(?:ref|media)\b[^>]*?\b(?:href|src)\s*=\s*(?:"([^"]*)"|'([^']*)')"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = content as NSString
        let matches = regex.matches(in: content, range: NSRange(location: 0, length: ns.length))
        var urls: [URL] = []
        for match in matches {
            let rawRange: NSRange
            if match.range(at: 1).location != NSNotFound {
                rawRange = match.range(at: 1)
            } else if match.range(at: 2).location != NSNotFound {
                rawRange = match.range(at: 2)
            } else {
                continue
            }
            let raw = decodeXMLEntities(ns.substring(with: rawRange)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty, let resolved = resolveEntry(raw, baseDir: baseDir) {
                urls.append(resolved)
            }
        }
        return urls
    }

    nonisolated private static func parseCUE(content: String, baseDir: URL) -> [URL] {
        var urls: [URL] = []
        var seenPaths: Set<String> = []
        let lines = content.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.uppercased().hasPrefix("FILE ") else { continue }
            let rest = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)

            let fileEntry: String
            if rest.hasPrefix("\""), let closingQuote = rest.dropFirst().firstIndex(of: "\"") {
                fileEntry = String(rest[rest.index(after: rest.startIndex)..<closingQuote])
            } else {
                // Unquoted: FILE filename.wav WAVE -> drop trailing type token
                let parts = rest.split(separator: " ")
                if parts.count >= 2 {
                    fileEntry = parts.dropLast().joined(separator: " ")
                } else {
                    fileEntry = rest
                }
            }

            if !fileEntry.isEmpty,
               let resolved = resolveEntry(fileEntry, baseDir: baseDir),
               seenPaths.insert(resolved.path).inserted {
                urls.append(resolved)
            }
        }
        return urls
    }

    nonisolated private static func decodeXMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    nonisolated private static func resolveEntry(_ raw: String, baseDir: URL) -> URL? {
        let fm = FileManager.default
        let candidate: URL
        if raw.lowercased().hasPrefix("file://"), let fileURL = URL(string: raw) {
            candidate = fileURL
        } else if raw.hasPrefix("/") {
            candidate = URL(fileURLWithPath: raw)
        } else if raw.hasPrefix("~") {
            let expanded = (raw as NSString).expandingTildeInPath
            candidate = URL(fileURLWithPath: expanded)
        } else {
            // Relative path inside playlist directory (normalize Windows backslashes too!)
            let normalized = raw.replacingOccurrences(of: "\\", with: "/")
            candidate = baseDir.appendingPathComponent(normalized).standardizedFileURL
        }

        if fm.fileExists(atPath: candidate.path) {
            return candidate
        }

        if let decoded = raw.removingPercentEncoding, decoded != raw {
            let decodedCandidate: URL
            if decoded.lowercased().hasPrefix("file://"), let fileURL = URL(string: decoded) {
                decodedCandidate = fileURL
            } else if decoded.hasPrefix("/") {
                decodedCandidate = URL(fileURLWithPath: decoded)
            } else if decoded.hasPrefix("~") {
                decodedCandidate = URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath)
            } else {
                let normalized = decoded.replacingOccurrences(of: "\\", with: "/")
                decodedCandidate = baseDir.appendingPathComponent(normalized).standardizedFileURL
            }
            if fm.fileExists(atPath: decodedCandidate.path) {
                return decodedCandidate
            }
        }
        return nil
    }

    /// "Artist - Title" on one line: a line break in a tag would start another entry.
    private static func displayName(_ track: Track) -> String {
        (track.artist.isEmpty ? track.title : "\(track.artist) - \(track.title)")
            .components(separatedBy: .newlines).joined(separator: " ")
    }

    /// Exports tracks to UTF-8 M3U8 playlist format.
    static func exportM3U8(tracks: [Track], to destinationURL: URL) throws {
        var lines: [String] = ["#EXTM3U"]
        for track in tracks {
            let secs = Int(track.duration.rounded())
            let display = displayName(track)
            lines.append("#EXTINF:\(secs),\(display)")
            lines.append(track.url.path)
        }
        let output = lines.joined(separator: "\n") + "\n"
        try output.write(to: destinationURL, atomically: true, encoding: .utf8)
    }

    /// Exports tracks to PLS playlist format.
    static func exportPLS(tracks: [Track], to destinationURL: URL) throws {
        var lines: [String] = ["[playlist]"]
        for (idx, track) in tracks.enumerated() {
            let n = idx + 1
            let display = displayName(track)
            lines.append("File\(n)=\(track.url.path)")
            lines.append("Title\(n)=\(display)")
            lines.append("Length\(n)=\(Int(track.duration.rounded()))")
        }
        lines.append("NumberOfEntries=\(tracks.count)")
        lines.append("Version=2")
        let output = lines.joined(separator: "\n") + "\n"
        try output.write(to: destinationURL, atomically: true, encoding: .utf8)
    }
}
