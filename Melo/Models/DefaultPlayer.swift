import AppKit
import Observation
import UniformTypeIdentifiers

/// Makes Melo the app Finder uses for the files it can play, and can hand them back to the previous apps.
@MainActor
@Observable
final class DefaultPlayer {
    enum Group: CaseIterable {
        case audio, video
    }

    /// The system calls, replaceable so tests never change the user's file associations.
    struct System {
        var handler: @MainActor (UTType) -> URL?
        var setHandler: @MainActor (URL, UTType) async throws -> Void

        static let live = System(
            handler: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
            setHandler: { try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpen: $1) }
        )
    }

    private(set) var isWorking = false
    private(set) var message: String?
    /// How many of each group's file types open in Melo.
    private(set) var claimed: [Group: Int] = [:]
    private(set) var canRestore = false

    static let types: [Group: [UTType]] = resolveTypes()

    private static let previousAppsKey = "previousDefaultApps"
    private let system: System
    private let defaults: UserDefaults
    private let appURL: URL
    private let bundleID: String

    init(system: System = .live, defaults: UserDefaults = .standard, appURL: URL = Bundle.main.bundleURL,
         bundleID: String = Bundle.main.bundleIdentifier ?? "com.macloving.melo") {
        self.system = system
        self.defaults = defaults
        self.appURL = appURL
        self.bundleID = bundleID
    }

    func isDefault(for group: Group) -> Bool {
        let total = Self.types[group]?.count ?? 0
        return total > 0 && claimed[group] == total
    }

    func refresh() {
        for group in Group.allCases {
            claimed[group] = Self.types[group, default: []].filter { opensInMelo($0) }.count
        }
        canRestore = !previousApps.isEmpty
    }

    func claim(_ groups: [Group]) async {
        guard !isWorking else { return }
        guard !appURL.path.contains("/AppTranslocation/"), !Self.isOnReadOnlyVolume(appURL) else {
            message = "Move Melo to your Applications folder first, then try again."
            return
        }
        let types = groups.flatMap { Self.types[$0, default: []] }
        await run(types.filter { !opensInMelo($0) }.map { ($0, appURL) }, remember: true)
        let left = types.filter { !opensInMelo($0) }.count
        message = left == 0 ? "These files now open in Melo." : "macOS kept the current app for \(left) of \(types.count) file types."
    }

    /// Gives each type back to the app that opened it before, unless the user has changed it since.
    func restorePrevious() async {
        guard !isWorking else { return }
        let saved = previousApps
        let changes = saved.compactMap { identifier, path -> (UTType, URL)? in
            guard let type = UTType(identifier), opensInMelo(type), FileManager.default.fileExists(atPath: path) else { return nil }
            return (type, URL(fileURLWithPath: path))
        }
        await run(changes, remember: false)
        let failed = Set(changes.map(\.0).filter { opensInMelo($0) }.map(\.identifier))
        previousApps = saved.filter { failed.contains($0.key) }
        canRestore = !failed.isEmpty
        message = failed.isEmpty ? "Your previous apps open these files again." : "macOS kept Melo for \(failed.count) file types."
    }

    private func run(_ changes: [(UTType, URL)], remember: Bool) async {
        isWorking = true
        message = nil
        for (type, app) in changes {
            let previous = system.handler(type)
            do {
                try await system.setHandler(app, type)
                if remember, let previous { previousApps[type.identifier] = previous.path }
            } catch let error as CocoaError where error.code == .userCancelled {
                break
            } catch {
                continue
            }
        }
        isWorking = false
        refresh()
    }

    private var previousApps: [String: String] {
        get { defaults.dictionary(forKey: Self.previousAppsKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Self.previousAppsKey) }
    }

    private func opensInMelo(_ type: UTType) -> Bool {
        guard let handler = system.handler(type) else { return false }
        return handler.standardizedFileURL == appURL.standardizedFileURL || Bundle(url: handler)?.bundleIdentifier == bundleID
    }

    private static func isOnReadOnlyVolume(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
    }

    // MARK: - File types

    /// Extensions Melo plays but should not take over: other kinds of documents use the same ending
    /// (.ts is also TypeScript), or the files are usually copy-protected and only play in Books or Music.
    static let leftAlone: Set<String> = [
        "ts", "raw", "pcm", "iff", "sf", "ast", "scd", "msf", "musx", "vpk", "sph", "nist", "ads",
        "m4p", "aa", "aax"
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mkv", "mov", "avi", "flv", "f4v", "ogv", "m2ts", "mts", "wmv", "asf", "mpg", "mpeg", "mpe",
        "vob", "mxf", "nut", "divx", "wtv", "rm", "rmvb", "3gp", "3g2", "webm"
    ]

    private static func resolveTypes() -> [Group: [UTType]] {
        var result: [Group: [UTType]] = [:]
        var seen: Set<String> = []
        for ext in PlaylistParser.audioExtensions.union(PlaylistParser.playlistExtensions).subtracting(leftAlone).sorted() {
            guard let type = UTType(filenameExtension: ext) else { continue }
            let isPlaylist = PlaylistParser.playlistExtensions.contains(ext)
            // Another app may define the ending as something else, e.g. .spx is also a System Information report.
            guard type.isDynamic || isPlaylist || type.conforms(to: .audiovisualContent) else { continue }
            guard seen.insert(type.identifier).inserted else { continue }
            let isVideo = !isPlaylist && (type.conforms(to: .movie) || videoExtensions.contains(ext))
            result[isVideo ? .video : .audio, default: []].append(type)
        }
        return result
    }
}
