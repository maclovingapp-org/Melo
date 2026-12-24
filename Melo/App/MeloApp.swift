import SwiftUI
import AppKit
import MaclovingKit

@MainActor
final class MeloAppDelegate: NSObject, NSApplicationDelegate {
    let store = PlayerStore()
    let windowManager = MeloWindowManager()
    let macloving = Macloving(appSlug: "melo")
    private var pendingOpenURLs: [URL] = []
    private var keyMonitor: Any?

    static weak var shared: MeloAppDelegate?

    override init() {
        super.init()
        Self.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // As a unit-test host, build the window but never show it or take focus from the user.
        guard !MeloRuntime.isRunningTests else {
            NSApp.setActivationPolicy(.prohibited)
            windowManager.createAndShow(store: store)
            return
        }
        NSApp.setActivationPolicy(.regular)

        windowManager.createAndShow(store: store)
        NSApp.activate(ignoringOtherApps: true)

        installKeyboardMonitor()
        deliverPendingURLsIfReady()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if windowManager.window != nil {
            store.importURLs(urls, replaceQueue: false, autoPlay: true)
            windowManager.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            pendingOpenURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowManager.createAndShow(store: store)
        return true
    }

    func deliverPendingURLsIfReady() {
        guard !pendingOpenURLs.isEmpty else { return }
        let urls = pendingOpenURLs
        pendingOpenURLs.removeAll()
        store.importURLs(urls, replaceQueue: false, autoPlay: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveBeforeQuitting()
    }

    /// The player window isn't a SwiftUI scene, so it opens Settings through the app menu.
    func openSettings() {
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) else { return }
        menu.performActionForItem(at: index)
    }

    private func installKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Settings, About and popovers keep their own keys
            guard let self, event.window is MeloWindow else { return event }
            let store = self.store
            // Never intercept plain keys while user is typing in Search or a dialog text field
            if let responder = event.window?.firstResponder, responder is NSTextView {
                if event.keyCode == 53 && store.isSearchVisible {
                    withAnimation(MeloMotion.snappy) {
                        store.isSearchVisible = false
                        store.searchQuery = ""
                    }
                    event.window?.makeFirstResponder(nil)
                    return nil
                }
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return event }

            switch event.keyCode {
            case 49: // Space -> Play/Pause
                if !store.tracks.isEmpty {
                    store.togglePlayPause()
                    return nil
                }
            case 123: // Left arrow -> Seek -5s
                if store.currentTrack != nil {
                    store.seekRelative(-5)
                    return nil
                }
            case 124: // Right arrow -> Seek +5s
                if store.currentTrack != nil {
                    store.seekRelative(5)
                    return nil
                }
            case 125: // Down arrow -> Select next track in playlist
                if store.activeTab == .playlist && !store.isMiniMode && !store.filteredTracks.isEmpty {
                    store.selectNextTrack()
                    return nil
                }
            case 126: // Up arrow -> Select previous track in playlist
                if store.activeTab == .playlist && !store.isMiniMode && !store.filteredTracks.isEmpty {
                    store.selectPreviousTrack()
                    return nil
                }
            case 36, 76: // Return / Enter -> Play selected track
                if store.activeTab == .playlist, !store.isMiniMode,
                   let selID = store.selectedTrackID,
                   let track = store.tracks.first(where: { $0.id == selID }) {
                    withAnimation(MeloMotion.snappy) {
                        store.playTrack(track)
                    }
                    return nil
                }
            case 51, 117: // Delete / Forward Delete -> Remove selected track
                if store.activeTab == .playlist, !store.isMiniMode,
                   let selID = store.selectedTrackID,
                   let track = store.tracks.first(where: { $0.id == selID }) {
                    withAnimation(MeloMotion.snappy) {
                        store.removeTrack(track)
                    }
                    return nil
                }
            case 53: // Escape -> Close search
                if store.isSearchVisible {
                    withAnimation(MeloMotion.snappy) {
                        store.isSearchVisible = false
                        store.searchQuery = ""
                    }
                    return nil
                }
            default:
                break
            }
            return event
        }
    }
}

@main
struct MeloApp: App {
    @NSApplicationDelegateAdaptor(MeloAppDelegate.self) private var appDelegate

    private var store: PlayerStore { appDelegate.store }

    private func showTab(_ tab: PlayerTab) {
        withAnimation(MeloMotion.tabGlide) {
            store.isMiniMode = false
            store.activeTab = tab
        }
    }

    var body: some Scene {
        // Pure borderless MeloWindow is presented by MeloAppDelegate;
        Settings {
            SettingsView(updates: appDelegate.macloving.updates)
                .environment(store)
        }
        .commands {
            // Official Macloving shared About window + Sparkle Check for Updates
            MaclovingAboutCommand()
            CommandGroup(after: .appSettings) {
                Button("Check for Updates…") {
                    appDelegate.macloving.updates.checkForUpdates()
                }
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo Queue Change") {
                    withAnimation(MeloMotion.snappy) {
                        store.undoLastQueueAction()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!store.canUndoQueue)
            }

            CommandGroup(replacing: .newItem) {
                Button("Add Audio Files or Folders…") {
                    store.openFilePicker()
                }
                .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("Export Playlist (M3U8)…") {
                    store.exportCurrentPlaylist(asPLS: false)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(store.tracks.isEmpty)

                Button("Clear Playlist") {
                    withAnimation(MeloMotion.snappy) {
                        store.clearPlaylist()
                    }
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(store.tracks.isEmpty)
            }

            CommandMenu("Playback") {
                Button(store.isPlaying ? "Pause" : "Play") {
                    store.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(store.tracks.isEmpty)

                Button("Next Track") {
                    store.nextTrack()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(store.tracks.isEmpty)

                Button("Previous Track") {
                    store.previousTrack()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(store.tracks.isEmpty)

                Divider()

                Button("Seek Forward 5s") {
                    store.seekRelative(5)
                }
                .keyboardShortcut(.rightArrow, modifiers: .option)
                .disabled(store.currentTrack == nil)

                Button("Seek Backward 5s") {
                    store.seekRelative(-5)
                }
                .keyboardShortcut(.leftArrow, modifiers: .option)
                .disabled(store.currentTrack == nil)

                Divider()

                Button("Volume Up") {
                    store.adjustVolume(by: 0.05)
                }
                .keyboardShortcut(.upArrow, modifiers: .command)

                Button("Volume Down") {
                    store.adjustVolume(by: -0.05)
                }
                .keyboardShortcut(.downArrow, modifiers: .command)

                Button(store.isMuted ? "Unmute" : "Mute") {
                    store.toggleMute()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Divider()

                Button(store.isShuffleEnabled ? "Disable Shuffle" : "Enable Shuffle") {
                    store.toggleShuffle()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("Cycle Repeat Mode (\(store.repeatMode.label))") {
                    store.cycleRepeatMode()
                }
                .keyboardShortcut("r", modifiers: .command)
            }

            CommandMenu("View") {
                Button(store.isMiniMode ? "Expand Player" : "Mini-Player Mode") {
                    withAnimation(MeloMotion.smooth) {
                        store.isMiniMode.toggle()
                    }
                }
                .keyboardShortcut("m", modifiers: .command)

                Button("Find in Playlist") {
                    withAnimation(MeloMotion.snappy) {
                        if store.isMiniMode { store.isMiniMode = false }
                        store.activeTab = .playlist
                        store.isSearchVisible = true
                    }
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Jump to Playing Track") {
                    store.jumpToCurrentTrack()
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(store.currentTrack == nil)

                Divider()

                Button(store.isAlwaysOnTop ? "Disable Always on Top" : "Float Always on Top") {
                    store.isAlwaysOnTop.toggle()
                }
                .keyboardShortcut("t", modifiers: [.command, .option])

                Divider()

                Button("Playlist") {
                    showTab(.playlist)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Collections") {
                    showTab(.collections)
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Equalizer") {
                    showTab(.equalizer)
                }
                .keyboardShortcut("3", modifiers: .command)
            }
        }
    }
}
