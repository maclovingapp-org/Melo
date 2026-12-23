import Foundation

struct EQPreset: Identifiable, Equatable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let gains: [Float] // 10 bands in dB, range [-12, +12]

    static let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let frequencyLabels: [String] = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    static let flat = EQPreset(id: "flat", name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    static let acoustic = EQPreset(id: "acoustic", name: "Acoustic", gains: [4, 3.5, 2.5, 1, 1.5, 1.5, 2.5, 3, 2.5, 1.5])
    static let bassBoost = EQPreset(id: "bass", name: "Bass Boost", gains: [6, 5.5, 4.5, 2.5, 0.5, 0, 0, 0, 0, 0])
    static let classical = EQPreset(id: "classical", name: "Classical", gains: [4.5, 3.5, 2.5, 1.5, -1, -1, 0, 2, 3, 3.5])
    static let electronic = EQPreset(id: "electronic", name: "Electronic", gains: [4.5, 4, 1.5, 0, -2, 2, 1, 1.5, 4, 4.5])
    static let jazz = EQPreset(id: "jazz", name: "Jazz", gains: [3.5, 2.5, 1, 1.5, -1.5, -1.5, 0, 1.5, 3, 3.5])
    static let lateNight = EQPreset(id: "latenight", name: "Late Night", gains: [2.5, 2, 1, 0, 1.5, 2.5, 2, 1, -1.5, -2.5])
    static let pop = EQPreset(id: "pop", name: "Pop", gains: [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5])
    static let rock = EQPreset(id: "rock", name: "Rock", gains: [4.5, 3.5, 2, 0, -1, -0.5, 1.5, 3, 4, 4.5])
    static let vocal = EQPreset(id: "vocal", name: "Vocal", gains: [-2, -2.5, -1.5, 1.5, 4, 4.5, 3.5, 1.5, 0, -1])

    static let builtIn: [EQPreset] = [
        .flat, .acoustic, .bassBoost, .classical, .electronic, .jazz, .lateNight, .pop, .rock, .vocal
    ]
}
