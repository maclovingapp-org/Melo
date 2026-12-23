import Accelerate
import Foundation

/// Splits the engine's output into log-spaced frequency bands for the display's light.
/// Not thread-safe: one instance belongs to one audio tap.
final class SpectrumAnalyzer: @unchecked Sendable {
    static let bandCount = 24
    static let silence = [Float](repeating: 0, count: bandCount)

    private static let fftSize = 4096
    private static let lowestHz: Float = 45
    private static let highestHz: Float = 16_000

    private let bins: [Range<Int>]
    private let tilt: [Float]
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
    private let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!

    private var history = [Float](repeating: 0, count: fftSize)
    private var windowed = [Float](repeating: 0, count: fftSize)
    private var real = [Float](repeating: 0, count: fftSize / 2)
    private var imaginary = [Float](repeating: 0, count: fftSize / 2)
    private var power = [Float](repeating: 0, count: fftSize / 2)

    init(sampleRate: Double) {
        let binWidth = Float(sampleRate) / Float(Self.fftSize)
        let ratio = Self.highestHz / Self.lowestHz
        let edges = (0...Self.bandCount).map { Self.lowestHz * pow(ratio, Float($0) / Float(Self.bandCount)) }
        bins = (0..<Self.bandCount).map { band in
            let low = Int((edges[band] / binWidth).rounded())
            let high = Int((edges[band + 1] / binWidth).rounded())
            return min(low, Self.fftSize / 2 - 1)..<min(max(high, low + 1), Self.fftSize / 2)
        }
        // Music gets quieter towards the treble. Lift it so the whole width takes part.
        tilt = (0..<Self.bandCount).map { 1.5 * log2(sqrt(edges[$0] * edges[$0 + 1]) / 1_000) }
    }

    /// Adds the newest samples and returns each band's level, 0...1.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) -> [Float] {
        let size = Self.fftSize
        let fresh = min(count, size), skipped = count - fresh
        history.withUnsafeMutableBufferPointer { buffer in
            let base = buffer.baseAddress!
            memmove(base, base + fresh, (size - fresh) * MemoryLayout<Float>.stride)
            for i in 0..<fresh {
                base[size - fresh + i] = 0.5 * (left[skipped + i] + right[skipped + i])
            }
        }

        vDSP.multiply(history, window, result: &windowed)
        real.withUnsafeMutableBufferPointer { realPart in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPart in
                var split = DSPSplitComplex(realp: realPart.baseAddress!, imagp: imaginaryPart.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2))
                }
                fft.forward(input: split, output: &split)
                vDSP.squareMagnitudes(split, result: &power)
            }
        }

        // A full-scale sine sums to 1: the packed FFT doubles, the Hann window halves and spreads by 1.5 bins.
        let scale = 1 / (Float(size / 2) * Float(size / 2) * 1.5)
        return bins.indices.map { band in
            let sum = bins[band].reduce(Float(0)) { $0 + power[$1] } * scale
            let decibels = 10 * log10(max(sum, 1e-12)) + tilt[band]
            return max(0, min(1, (decibels + 58) / 55))
        }
    }

    /// One display step: quick to rise, slower to fall.
    static func eased(_ current: [Float], toward target: [Float]) -> [Float] {
        zip(current, target).map { $0 + ($1 - $0) * ($1 > $0 ? 0.5 : 0.16) }
    }
}
