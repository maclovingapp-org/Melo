import Foundation
import AppKit
import SwiftUI
import CoreImage
import ImageIO
import Observation
import UniformTypeIdentifiers

enum MeloRuntime {
    /// True when the app was launched by XCTest as a test host.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}

enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off
    case all
    case one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var label: String {
        switch self {
        case .off: return "Repeat Off"
        case .all: return "Repeat All"
        case .one: return "Repeat One"
        }
    }

    var iconName: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

enum PlayerTab: Hashable, Sendable {
    case playlist
    case collections
    case equalizer
}

@MainActor
@Observable
final class PlayerStore {
    // MARK: - Navigation & Window UI State
    var activeTab: PlayerTab = .playlist
    var isMiniMode: Bool = false
    var isAlwaysOnTop: Bool = false {
        didSet { persistState() }
    }
    var isSearchVisible: Bool = false
    var searchQuery: String = ""
    /// True while the visible queue is taller than its panel.
    var isQueueScrollable: Bool = false
    var showRemainingTime: Bool = true {
        didSet { persistState() }
    }
    var scrollToCurrentTrigger: Int = 0
    var scrollToSelectedTrigger: Int = 0
    var selectedTrackID: UUID?
    var statusMessage: String?
    var statusCanUndo: Bool = false
    var showSaveCollectionPrompt: Bool = false

    // MARK: - Queue & Playback State
    var tracks: [Track] = []
    var currentTrackID: UUID?
    var isPlaying: Bool = false
    var currentTime: TimeInterval = 0
    var isScrubbing: Bool = false
    var scrubPreviewTime: TimeInterval = 0
    var audioLevels: AudioMeterLevels = .zero
    /// Frequency band levels for the display, eased once per progress tick.
    var spectrum: [Float] = SpectrumAnalyzer.silence

    var isShuffleEnabled: Bool = false {
        didSet {
            rebuildShuffleOrder()
            persistState()
        }
    }
    var repeatMode: RepeatMode = .off {
        didSet { persistState() }
    }

    // MARK: - Volume & Audio Output
    var volume: Float = 0.85 {
        didSet {
            let clamped = max(0, min(1, volume))
            if volume != clamped { volume = clamped; return }
            if clamped > 0 && isMuted { isMuted = false }
            engine.setVolume(clamped)
            persistState()
        }
    }
    var isMuted: Bool = false {
        didSet {
            engine.setMuted(isMuted)
            persistState()
        }
    }

    // MARK: - 10-Band Equalizer
    var isEQEnabled: Bool = false {
        didSet { syncEQ() }
    }
    var eqPreamp: Float = 0.0 {
        didSet { syncEQ() }
    }
    var eqGains: [Float] = EQPreset.flat.gains {
        didSet { syncEQ() }
    }
    var selectedEQPresetID: String = EQPreset.flat.id {
        didSet { persistState() }
    }

    // MARK: - Collections (Saved Playlists)
    var collections: [SavedCollection] = []
    var selectedCollectionID: UUID?

    // MARK: - Current Track Artwork
    var currentArtwork: NSImage?
    private var artworkCache: [URL: NSImage] = [:]
    /// Files whose picture is being read, or couldn't be.
    @ObservationIgnored private var artworkLoads: Set<URL> = []
    private var artworkMisses: Set<URL> = []

    // MARK: - Queue Undo
    struct QueueUndoSnapshot: Sendable {
        let tracks: [Track]
        let currentTrackID: UUID?
        let selectedTrackID: UUID?
        let currentTime: TimeInterval
        let wasPlaying: Bool
    }
    private var pendingUndo: QueueUndoSnapshot?
    var canUndoQueue: Bool { pendingUndo != nil }

    // MARK: - Subsystems
    let deviceManager = AudioDeviceManager()
    private let engine = AudioEngine()
    private let nowPlaying = NowPlayingManager()

    private var shuffleOrder: [UUID] = []
    private var progressTimer: Timer?
    private var statusDismissTask: Task<Void, Never>?
    private var isRestoringState = false
    private var saveTask: Task<Void, Never>?
    private var isLoadedInEngine = false

    // MARK: - Computed Properties

    var currentTrack: Track? { currentIndex.map { tracks[$0] } }

    /// Read many times a second, so it looks where the track was last before it looks everywhere.
    var currentIndex: Int? {
        guard let id = currentTrackID else { return nil }
        if tracks.indices.contains(lastIndex), tracks[lastIndex].id == id { return lastIndex }
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return nil }
        lastIndex = index
        return index
    }
    @ObservationIgnored private var lastIndex = 0

    var filteredTracks: [Track] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tracks }
        return tracks.filter { track in
            track.title.localizedCaseInsensitiveContains(q) ||
            track.artist.localizedCaseInsensitiveContains(q) ||
            track.album.localizedCaseInsensitiveContains(q) ||
            track.codecName.localizedCaseInsensitiveContains(q)
        }
    }

    var totalPlaylistDuration: TimeInterval {
        tracks.reduce(0) { $0 + $1.duration }
    }

    var displayDuration: TimeInterval {
        currentTrack?.duration ?? 0
    }

    var displayProgress: Double {
        guard displayDuration > 0 else { return 0 }
        return max(0, min(1, displayTime / displayDuration))
    }

    /// The position the deck shows: the jog/scrub target while scrubbing, otherwise live playback time.
    var displayTime: TimeInterval {
        isScrubbing ? scrubPreviewTime : currentTime
    }

    // MARK: - Init

    init() {
        setupCallbacks()
        restoreState()
        syncEQ()
        engine.setVolume(volume)
        engine.setMuted(isMuted)
        nowPlaying.configure()
    }

    private func setupCallbacks() {
        engine.onTrackFinished = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleTrackFinished()
            }
        }

        engine.onError = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stop()
                self.showStatus("Playback error: \(message)")
            }
        }

        deviceManager.onDeviceSelected = { [weak self] deviceID in
            self?.engine.setOutputDevice(deviceID)
        }

        nowPlaying.onPlay = { [weak self] in self?.resumeOrPlay() }
        nowPlaying.onPause = { [weak self] in self?.pause() }
        nowPlaying.onTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        nowPlaying.onNext = { [weak self] in self?.nextTrack() }
        nowPlaying.onPrevious = { [weak self] in self?.previousTrack() }
        nowPlaying.onSeek = { [weak self] target in self?.seek(to: target) }
    }

    // MARK: - Playback Controls

    func playTrack(_ track: Track) {
        guard FileManager.default.fileExists(atPath: track.url.path) else {
            showStatus("File not found: \(track.url.lastPathComponent)")
            return
        }

        currentTrackID = track.id
        selectedTrackID = track.id
        currentTime = 0
        isPlaying = true
        isLoadedInEngine = true
        engine.loadAndPlay(url: track.url, startTime: 0, autoPlay: true)
        startProgressTimer()
        loadArtworkForCurrentTrack(track)
        updateNowPlaying()
        persistState()
    }

    func playTrack(at index: Int) {
        guard tracks.indices.contains(index) else { return }
        playTrack(tracks[index])
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resumeOrPlay()
        }
    }

    func resumeOrPlay() {
        guard !tracks.isEmpty else { return }
        if let current = currentTrack {
            if !isLoadedInEngine {
                isPlaying = true
                isLoadedInEngine = true
                engine.loadAndPlay(url: current.url, startTime: currentTime, autoPlay: true)
            } else {
                isPlaying = true
                engine.play()
            }
            startProgressTimer()
            updateNowPlaying()
        } else {
            playTrack(tracks[0])
        }
    }

    func pause() {
        guard isPlaying else { return }
        currentTime = engine.currentTime()
        engine.pause()
        isPlaying = false
        audioLevels = .zero
        spectrum = SpectrumAnalyzer.silence
        stopProgressTimer()
        updateNowPlaying()
    }

    func stop() {
        engine.stop()
        isPlaying = false
        isLoadedInEngine = false
        currentTime = 0
        audioLevels = .zero
        spectrum = SpectrumAnalyzer.silence
        stopProgressTimer()
        updateNowPlaying()
    }

    func nextTrack() {
        guard !tracks.isEmpty else { return }
        advance()
    }

    /// Plays the next available track, or stops at the end of the queue.
    private func advance() {
        // Files can disappear while queued, so skip the ones that are gone.
        if let next = upcomingTracks().first(where: { FileManager.default.fileExists(atPath: $0.url.path) }) {
            playTrack(next)
        } else {
            stop()
        }
    }

    /// Tracks after the current one in playing order. With Repeat All it wraps around and ends with the current track.
    private func upcomingTracks() -> [Track] {
        guard isShuffleEnabled else {
            guard let index = currentIndex else { return tracks }
            return Array(tracks[(index + 1)...]) + (repeatMode == .all ? Array(tracks[...index]) : [])
        }
        if shuffleOrder.count != tracks.count { rebuildShuffleOrder() }
        var order = shuffleOrder[...]
        if let current = currentTrackID, let position = shuffleOrder.firstIndex(of: current) {
            order = shuffleOrder[(position + 1)...]
            if repeatMode == .all {
                if order.isEmpty {
                    // New round with every track, but not the one that just played first.
                    shuffleOrder.shuffle()
                    if shuffleOrder.count > 1, shuffleOrder[0] == current {
                        shuffleOrder.swapAt(0, Int.random(in: 1..<shuffleOrder.count))
                    }
                    order = shuffleOrder[...]
                } else {
                    order += shuffleOrder[...position]
                }
            }
        }
        let byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byID[$0] }
    }

    func previousTrack() {
        guard !tracks.isEmpty else { return }

        // Standard player behavior: if > 3 seconds into track, restart current track first
        if currentTime > 3.0, let current = currentTrack {
            seek(to: 0)
            if !isPlaying {
                playTrack(current)
            }
            return
        }

        if isShuffleEnabled, let currID = currentTrackID,
           let pos = shuffleOrder.firstIndex(of: currID), pos > 0 {
            if let prev = tracks.first(where: { $0.id == shuffleOrder[pos - 1] }) {
                playTrack(prev)
                return
            }
        }

        guard let idx = currentIndex else {
            playTrack(tracks[0])
            return
        }

        if idx > 0 {
            playTrack(tracks[idx - 1])
        } else if repeatMode == .all, let last = tracks.last {
            playTrack(last)
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let track = currentTrack else { return }
        let clamped = max(0, min(track.duration, seconds))
        currentTime = clamped
        if !isLoadedInEngine {
            isLoadedInEngine = true
            engine.loadAndPlay(url: track.url, startTime: clamped, autoPlay: isPlaying)
        } else {
            engine.seek(to: clamped)
        }
        updateNowPlaying()
    }

    func seekRelative(_ delta: TimeInterval) {
        seek(to: currentTime + delta)
    }

    func adjustVolume(by delta: Float) {
        volume = max(0, min(1, volume + delta))
    }

    func toggleMute() {
        isMuted.toggle()
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
        showStatus(repeatMode.label)
    }

    func toggleShuffle() {
        isShuffleEnabled.toggle()
        showStatus(isShuffleEnabled ? "Shuffle On" : "Shuffle Off")
    }

    func jumpToCurrentTrack() {
        isMiniMode = false
        activeTab = .playlist
        if !searchQuery.isEmpty {
            searchQuery = ""
        }
        scrollToCurrentTrigger += 1
    }

    func handleTrackFinished() {
        if repeatMode == .one, let current = currentTrack, FileManager.default.fileExists(atPath: current.url.path) {
            playTrack(current)
        } else {
            advance()
        }
    }

    // MARK: - Playlist & File Management

    /// Imports files, folders, or M3U/M3U8/PLS playlists off the main thread for instant UI responsiveness.
    func importURLs(_ urls: [URL], replaceQueue: Bool = false, autoPlay: Bool = false) {
        guard !urls.isEmpty else { return }

        Task.detached(priority: .userInitiated) {
            let expanded = PlaylistParser.expandURLs(urls)
            var probed: [Track] = []
            probed.reserveCapacity(expanded.count)
            for fileURL in expanded {
                if let track = Track.probe(url: fileURL) {
                    probed.append(track)
                }
            }

            await MainActor.run { [weak self, probed] in
                guard let self else { return }
                guard !probed.isEmpty else {
                    self.showStatus("No playable audio files found")
                    return
                }

                self.pendingUndo = nil // Undoing an older change would drop the new tracks
                let wasEmpty = self.tracks.isEmpty
                if replaceQueue {
                    self.stop()
                    self.tracks = probed
                } else {
                    self.tracks.append(contentsOf: probed)
                }

                self.rebuildShuffleOrder()
                self.persistState()

                if autoPlay || replaceQueue || (wasEmpty && !self.isPlaying) {
                    if let first = probed.first {
                        self.playTrack(first)
                    }
                } else {
                    self.showStatus("Added \(probed.count) \(probed.count == 1 ? "track" : "tracks")")
                }
            }
        }
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "Add Audio Files, Folders, or Playlists"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .folder, .m3uPlaylist, .item]

        if panel.runModal() == .OK {
            importURLs(panel.urls, replaceQueue: false, autoPlay: tracks.isEmpty)
        }
    }

    func clearPlaylist() {
        guard !tracks.isEmpty else { return }
        let removedCount = tracks.count
        pendingUndo = QueueUndoSnapshot(
            tracks: tracks,
            currentTrackID: currentTrackID,
            selectedTrackID: selectedTrackID,
            currentTime: currentTime,
            wasPlaying: isPlaying
        )
        stop()
        tracks.removeAll()
        currentTrackID = nil
        selectedTrackID = nil
        currentArtwork = nil
        shuffleOrder.removeAll()
        persistState()
        showStatus("Cleared \(removedCount) \(removedCount == 1 ? "track" : "tracks")", undoable: true)
    }

    func removeTrack(_ track: Track) {
        guard let idx = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        pendingUndo = QueueUndoSnapshot(
            tracks: tracks,
            currentTrackID: currentTrackID,
            selectedTrackID: selectedTrackID,
            currentTime: currentTime,
            wasPlaying: isPlaying
        )
        let wasCurrent = (track.id == currentTrackID)
        let wasPlaying = isPlaying

        tracks.remove(at: idx)
        rebuildShuffleOrder()

        if selectedTrackID == track.id {
            selectedTrackID = tracks.isEmpty ? nil : tracks[min(idx, tracks.count - 1)].id
        }

        if wasCurrent {
            if tracks.isEmpty {
                stop()
                currentTrackID = nil
                currentArtwork = nil
            } else {
                let nextIdx = min(idx, tracks.count - 1)
                if wasPlaying {
                    playTrack(tracks[nextIdx])
                } else {
                    stop()
                    currentTrackID = tracks[nextIdx].id
                    loadArtworkForCurrentTrack(tracks[nextIdx])
                }
            }
        }
        persistState()
        showStatus("Removed \"\(track.title)\"", undoable: true)
    }

    func undoLastQueueAction() {
        guard let snapshot = pendingUndo else { return }
        pendingUndo = nil
        // When the same track is still current, leave playback alone instead of jumping back in time.
        let keepsPlayback = currentTrackID != nil && currentTrackID == snapshot.currentTrackID
        if !keepsPlayback { stop() }
        tracks = snapshot.tracks
        currentTrackID = snapshot.currentTrackID
        selectedTrackID = snapshot.selectedTrackID
        rebuildShuffleOrder()

        if !keepsPlayback, let current = currentTrack {
            currentTime = snapshot.currentTime
            loadArtworkForCurrentTrack(current)
            if snapshot.wasPlaying {
                isPlaying = true
                isLoadedInEngine = true
                engine.loadAndPlay(url: current.url, startTime: snapshot.currentTime, autoPlay: true)
                startProgressTimer()
            } else {
                isLoadedInEngine = false
            }
            updateNowPlaying()
        }
        persistState()
        MeloHaptics.alignment()
        showStatus("Restored queue")
    }

    func selectNextTrack() {
        let list = filteredTracks
        guard !list.isEmpty else { return }
        if let selID = selectedTrackID, let idx = list.firstIndex(where: { $0.id == selID }) {
            selectedTrackID = list[min(idx + 1, list.count - 1)].id
        } else if let currID = currentTrackID, let idx = list.firstIndex(where: { $0.id == currID }) {
            selectedTrackID = list[min(idx + 1, list.count - 1)].id
        } else {
            selectedTrackID = list[0].id
        }
        scrollToSelectedTrigger += 1
    }

    func selectPreviousTrack() {
        let list = filteredTracks
        guard !list.isEmpty else { return }
        if let selID = selectedTrackID, let idx = list.firstIndex(where: { $0.id == selID }) {
            selectedTrackID = list[max(idx - 1, 0)].id
        } else if let currID = currentTrackID, let idx = list.firstIndex(where: { $0.id == currID }) {
            selectedTrackID = list[max(idx - 1, 0)].id
        } else {
            selectedTrackID = list[0].id
        }
        scrollToSelectedTrigger += 1
    }

    func playNext(_ track: Track) {
        guard let fromIdx = tracks.firstIndex(where: { $0.id == track.id }),
              let currIdx = currentIndex else { return }
        if fromIdx == currIdx || fromIdx == currIdx + 1 { return }
        let moved = tracks.remove(at: fromIdx)
        let insertIdx = fromIdx < currIdx ? currIdx : currIdx + 1
        tracks.insert(moved, at: min(insertIdx, tracks.count))
        shuffleOrder.removeAll { $0 == track.id }
        if let position = shuffleOrder.firstIndex(where: { $0 == currentTrackID }) {
            shuffleOrder.insert(track.id, at: position + 1)
        }
        persistState()
        showStatus("Queued next: \(track.title)")
    }

    func moveTrack(from sourceID: UUID, to targetID: UUID) {
        guard sourceID != targetID,
              let fromIdx = tracks.firstIndex(where: { $0.id == sourceID }),
              let toIdx = tracks.firstIndex(where: { $0.id == targetID }) else { return }
        let item = tracks.remove(at: fromIdx)
        tracks.insert(item, at: toIdx)
        persistState()
    }

    // MARK: - M3U8 / PLS Export

    func exportCurrentPlaylist(asPLS: Bool = false) {
        exportTracks(tracks, defaultName: "Melo Playlist", asPLS: asPLS)
    }

    func exportTracks(_ trackList: [Track], defaultName: String, asPLS: Bool = false) {
        guard !trackList.isEmpty else {
            showStatus("Playlist is empty")
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export Playlist"
        panel.nameFieldStringValue = "\(defaultName).\(asPLS ? "pls" : "m3u8")"
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let dest = panel.url {
            do {
                if asPLS || dest.pathExtension.lowercased() == "pls" {
                    try PlaylistParser.exportPLS(tracks: trackList, to: dest)
                } else {
                    try PlaylistParser.exportM3U8(tracks: trackList, to: dest)
                }
                showStatus("Exported \(dest.lastPathComponent)")
            } catch {
                showStatus("Export failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Collections (Saved Playlists)

    func saveQueueAsCollection(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !tracks.isEmpty else { return }
        // Clone track IDs so collection items are independent from queue mutations
        let cloned = tracks.map {
            Track(
                url: $0.url,
                title: $0.title,
                artist: $0.artist,
                album: $0.album,
                duration: $0.duration,
                codecName: $0.codecName,
                bitrateKbps: $0.bitrateKbps,
                bitDepth: $0.bitDepth,
                sampleRateHz: $0.sampleRateHz,
                channels: $0.channels,
                channelDescription: $0.channelDescription,
                isLossless: $0.isLossless,
                isMP3Pro: $0.isMP3Pro,
                hasArtwork: $0.hasArtwork
            )
        }
        let collection = SavedCollection(name: trimmed, tracks: cloned)
        collections.insert(collection, at: 0)
        persistState()
        showStatus("Saved \"\(trimmed)\"")
    }

    func addTrack(_ track: Track, to collectionID: UUID) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        let copy = Track(
            url: track.url,
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration,
            codecName: track.codecName,
            bitrateKbps: track.bitrateKbps,
            bitDepth: track.bitDepth,
            sampleRateHz: track.sampleRateHz,
            channels: track.channels,
            channelDescription: track.channelDescription,
            isLossless: track.isLossless,
            isMP3Pro: track.isMP3Pro,
            hasArtwork: track.hasArtwork
        )
        collections[idx].tracks.append(copy)
        persistState()
        showStatus("Added to \(collections[idx].name)")
    }

    func loadCollection(_ collection: SavedCollection, startingAt trackIndex: Int = 0, append: Bool = false) {
        guard !collection.tracks.isEmpty else { return }
        pendingUndo = nil
        let freshTracks = collection.tracks.map {
            Track(
                url: $0.url,
                title: $0.title,
                artist: $0.artist,
                album: $0.album,
                duration: $0.duration,
                codecName: $0.codecName,
                bitrateKbps: $0.bitrateKbps,
                bitDepth: $0.bitDepth,
                sampleRateHz: $0.sampleRateHz,
                channels: $0.channels,
                channelDescription: $0.channelDescription,
                isLossless: $0.isLossless,
                isMP3Pro: $0.isMP3Pro,
                hasArtwork: $0.hasArtwork
            )
        }

        if append {
            tracks.append(contentsOf: freshTracks)
            rebuildShuffleOrder()
            persistState()
            showStatus("Appended \(collection.name)")
        } else {
            tracks = freshTracks
            rebuildShuffleOrder()
            let safeIdx = max(0, min(trackIndex, freshTracks.count - 1))
            playTrack(freshTracks[safeIdx])
            activeTab = .playlist
        }
    }

    func deleteCollection(_ collection: SavedCollection) {
        collections.removeAll { $0.id == collection.id }
        if selectedCollectionID == collection.id {
            selectedCollectionID = nil
        }
        persistState()
    }

    func renameCollection(_ collectionID: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        collections[idx].name = trimmed
        persistState()
    }

    // MARK: - Equalizer Helpers

    func applyEQPreset(_ preset: EQPreset) {
        selectedEQPresetID = preset.id
        eqGains = preset.gains
        if preset.id != EQPreset.flat.id && !isEQEnabled {
            isEQEnabled = true
        }
        syncEQ()
    }

    func setEQBand(_ index: Int, gain: Float) {
        guard eqGains.indices.contains(index) else { return }
        eqGains[index] = max(-12, min(12, gain))
        selectedEQPresetID = "custom"
        if !isEQEnabled { isEQEnabled = true }
        syncEQ()
    }

    func resetEQ() {
        eqPreamp = 0
        applyEQPreset(.flat)
    }

    private func syncEQ() {
        engine.applyEQ(enabled: isEQEnabled, preamp: eqPreamp, gains: eqGains)
        persistState()
    }

    // MARK: - Artwork Helper

    /// The picture of the first track that has one, or nil while it's being read in the background.
    func artwork(forFirstOf tracks: [Track]) -> NSImage? {
        for track in tracks where track.hasArtwork && !artworkMisses.contains(track.url) {
            if let cached = artworkCache[track.url] { return cached }
            loadArtwork(for: track.url)
            return nil
        }
        return nil
    }

    private func loadArtwork(for url: URL) {
        guard artworkLoads.insert(url).inserted else { return }
        Task.detached(priority: .utility) {
            let image = Self.readArtwork(url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.artworkLoads.remove(url)
                if let image { self.cache(image, for: url) } else { self.artworkMisses.insert(url) }
                if self.currentTrack?.url == url {
                    self.currentArtwork = image
                    self.updateNowPlaying()
                }
            }
        }
    }

    private func cache(_ image: NSImage, for url: URL) {
        if artworkCache.count > 48 { artworkCache.removeAll() }
        artworkCache[url] = image
    }

    /// The largest picture is drawn 224 points wide. Covers of several thousand pixels take 100 MB each in memory.
    nonisolated private static let artworkPixels = 800

    nonisolated static func readArtwork(_ url: URL) -> NSImage? {
        guard let data = Track.extractArtworkData(for: url),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: artworkPixels
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private func loadArtworkForCurrentTrack(_ track: Track) {
        let url = track.url
        if let cached = artworkCache[url] {
            currentArtwork = cached
            return
        }
        guard track.hasArtwork else {
            currentArtwork = nil
            return
        }
        loadArtwork(for: url)
    }

    // MARK: - Internal Helpers

    private func rebuildShuffleOrder() {
        var ids = tracks.map(\.id)
        ids.shuffle()
        if let current = currentTrackID, let idx = ids.firstIndex(of: current) {
            ids.remove(at: idx)
            ids.insert(current, at: 0)
        }
        shuffleOrder = ids
    }

    private func startProgressTimer() {
        stopProgressTimer()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying else { return }
                if !self.isScrubbing {
                    self.currentTime = self.engine.currentTime()
                }
                self.audioLevels = self.engine.currentAudioLevels()
                self.spectrum = SpectrumAnalyzer.eased(self.spectrum, toward: self.engine.currentSpectrum())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func updateNowPlaying() {
        nowPlaying.update(
            track: currentTrack,
            artwork: currentArtwork,
            currentTime: currentTime,
            isPlaying: isPlaying
        )
    }

    func showStatus(_ message: String, undoable: Bool = false) {
        statusMessage = message
        statusCanUndo = undoable && pendingUndo != nil
        statusDismissTask?.cancel()
        let duration: Double = undoable ? 5.0 : 2.2
        statusDismissTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled {
                statusMessage = nil
                statusCanUndo = false
            }
        }
    }

    // MARK: - Persistence (Instant JSON store in Application Support/Melo)

    private struct PersistedState: Codable {
        var tracks: [Track]
        var currentTrackID: UUID?
        var collections: [SavedCollection]
        var volume: Float
        var isMuted: Bool
        var isShuffleEnabled: Bool
        var repeatMode: RepeatMode
        var isEQEnabled: Bool
        var eqPreamp: Float
        var eqGains: [Float]
        var selectedEQPresetID: String
        var isAlwaysOnTop: Bool
        var showRemainingTime: Bool?
    }

    static var stateFileURL: URL {
        // Unit tests run inside the app, so keep them away from the user's real queue and collections.
        let base = MeloRuntime.isRunningTests
            ? FileManager.default.temporaryDirectory.appendingPathComponent("MeloTests-\(ProcessInfo.processInfo.processIdentifier)")
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Melo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    private static let saveQueue = DispatchQueue(label: "com.macloving.melo.state", qos: .utility)

    /// Saves shortly after the last change, so dragging the volume slider doesn't write the file at every step.
    private func persistState() {
        guard !isRestoringState, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            // The whole queue and every collection are written each time, so not more than once a second.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveState()
        }
    }

    /// Writes a pending change before the app quits.
    func saveBeforeQuitting() {
        guard saveTask != nil else { return }
        saveState()
        Self.saveQueue.sync {}
    }

    private func saveState() {
        saveTask?.cancel()
        saveTask = nil
        let snapshot = PersistedState(
            tracks: tracks,
            currentTrackID: currentTrackID,
            collections: collections,
            volume: volume,
            isMuted: isMuted,
            isShuffleEnabled: isShuffleEnabled,
            repeatMode: repeatMode,
            isEQEnabled: isEQEnabled,
            eqPreamp: eqPreamp,
            eqGains: eqGains,
            selectedEQPresetID: selectedEQPresetID,
            isAlwaysOnTop: isAlwaysOnTop,
            showRemainingTime: showRemainingTime
        )
        let url = Self.stateFileURL
        // One queue keeps the writes in order, so an older state can't replace a newer one.
        Self.saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    nonisolated static func isOnMissingVolume(_ url: URL) -> Bool {
        let parts = url.pathComponents
        guard parts.count > 3, parts[1] == "Volumes" else { return false }
        return !FileManager.default.fileExists(atPath: "/Volumes/\(parts[2])")
    }

    private func restoreState() {
        let url = Self.stateFileURL
        guard let data = try? Data(contentsOf: url) else { return }
        guard let saved = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            // The next save would write over the queue and collections in it: keep the file.
            let name = "state-damaged-\(Int(Date.now.timeIntervalSince1970)).json"
            try? FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name))
            return
        }
        isRestoringState = true
        defer { isRestoringState = false }

        // Drop deleted files, but keep tracks on a drive that just isn't connected right now
        let validTracks = saved.tracks.filter { FileManager.default.fileExists(atPath: $0.url.path) || Self.isOnMissingVolume($0.url) }
        tracks = validTracks
        if let savedID = saved.currentTrackID, validTracks.contains(where: { $0.id == savedID }) {
            currentTrackID = savedID
        } else {
            currentTrackID = validTracks.first?.id
        }
        collections = saved.collections
        volume = saved.volume
        isMuted = saved.isMuted
        isShuffleEnabled = saved.isShuffleEnabled
        repeatMode = saved.repeatMode
        isEQEnabled = saved.isEQEnabled
        eqPreamp = saved.eqPreamp
        eqGains = saved.eqGains.count == 10 ? saved.eqGains : EQPreset.flat.gains
        selectedEQPresetID = saved.selectedEQPresetID
        isAlwaysOnTop = saved.isAlwaysOnTop
        showRemainingTime = saved.showRemainingTime ?? true
        rebuildShuffleOrder()

        if let curr = currentTrack {
            loadArtworkForCurrentTrack(curr)
        }
    }
}
