import Foundation

struct SavedCollection: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var tracks: [Track]
    var createdAt: Date

    init(id: UUID = UUID(), name: String, tracks: [Track], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.tracks = tracks
        self.createdAt = createdAt
    }

    var totalDuration: TimeInterval {
        tracks.reduce(0) { $0 + $1.duration }
    }

    var primarySubtitle: String {
        let artists = Set(tracks.map(\.artist).filter { !$0.isEmpty })
        if artists.count == 1, let artist = artists.first {
            return artist
        }
        return "\(tracks.count) \(tracks.count == 1 ? "track" : "tracks")"
    }
}
