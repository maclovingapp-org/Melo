import Foundation

/// Decodes a track once in the background and reduces it to bar heights for the deck's waveform strip.
enum WaveformAnalyzer {
    private static let blockFrames = 1024
    /// Heights only need a rough picture, so decode at a low rate.
    private static let sampleRate: Int32 = 16_000

    /// Linear amplitude (0...1) per bar, or `nil` when the file has no decodable audio (MIDI, missing file)
    /// or the surrounding task was cancelled.
    nonisolated static func amplitudes(url: URL, barCount: Int) async -> [Float]? {
        guard barCount > 0, !MIDIFileSupport.isMIDIFile(url) else { return nil }
        guard let decoder = url.path.withCString({ melo_decoder_open($0, sampleRate, nil, 0) }) else { return nil }
        defer { melo_decoder_close(decoder) }

        let totalFrames = melo_decoder_duration(decoder) * Double(sampleRate)
        guard totalFrames >= 1 else { return nil }

        var sums = [Float](repeating: 0, count: barCount)
        var counts = [Float](repeating: 0, count: barCount)
        var left = [Float](repeating: 0, count: blockFrames)
        var right = [Float](repeating: 0, count: blockFrames)
        var framePosition = 0
        var blocks = 0

        while true {
            let read = Int(melo_decoder_read_planar_f32(decoder, &left, &right, Int32(blockFrames)))
            guard read > 0 else { break }

            var peak: Float = 0
            for i in 0..<read {
                peak = max(peak, abs(left[i]), abs(right[i]))
            }
            let bar = min(barCount - 1, Int(Double(framePosition) / totalFrames * Double(barCount)))
            sums[bar] += peak
            counts[bar] += 1
            framePosition += read

            blocks += 1
            if blocks.isMultiple(of: 64) {
                if Task.isCancelled { return nil }
                await Task.yield()
            }
        }
        guard framePosition > 0 else { return nil }

        // Average of block peaks keeps the dynamics of loud masters visible. Very short clips can have
        // fewer blocks than bars, so empty bars repeat the previous one.
        var result = [Float](repeating: 0, count: barCount)
        for i in 0..<barCount {
            result[i] = counts[i] > 0 ? min(1, sums[i] / counts[i]) : (i > 0 ? result[i - 1] : 0)
        }
        return result
    }
}
