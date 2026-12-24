import MaclovingKit
import SwiftUI

/// Settings window: categories and search on the left, grouped controls on the right.
struct SettingsView: View {
    let updates: MaclovingUpdates?
    @State private var category: SettingsCategory
    @State private var query: String
    @State private var defaultPlayer: DefaultPlayer

    init(updates: MaclovingUpdates?, category: SettingsCategory = .general, query: String = "", defaultPlayer: DefaultPlayer = DefaultPlayer()) {
        self.updates = updates
        _category = State(initialValue: category)
        _query = State(initialValue: query)
        _defaultPlayer = State(initialValue: defaultPlayer)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 190)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(category.title)
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.leading, 20)
                    .padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)
                Form { page }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 640, height: 430)
        .tint(MeloTheme.play)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit { if let first = matches.first { category = first.category } }
                    .onExitCommand { query = "" }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(.quaternary.opacity(0.6), in: Capsule())
            .padding(.top, 12)

            ScrollView {
                VStack(spacing: 2) {
                    if isSearching {
                        ForEach(matches) { item in
                            SidebarRow(icon: item.category.icon, title: item.title, isSelected: false) {
                                category = item.category
                            }
                        }
                        if matches.isEmpty {
                            Text("No Results")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.top, 12)
                        }
                    } else {
                        ForEach(SettingsCategory.allCases) { item in
                            SidebarRow(icon: item.icon, title: item.title, isSelected: item == category) { category = item }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.black.opacity(0.15))
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var matches: [SettingsItem] {
        SettingsItem.matching(query)
    }

    // MARK: - Pages

    @ViewBuilder
    private var page: some View {
        switch category {
        case .general: GeneralSettings(updates: updates)
        case .playback: PlaybackSettings()
        case .files: FileSettings(player: defaultPlayer)
        }
    }
}

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, playback, files

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .playback: "Playback"
        case .files: "Default Player"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .playback: "play.circle"
        case .files: "doc.badge.gearshape"
        }
    }
}

/// One searchable setting.
struct SettingsItem: Identifiable {
    let title: String
    let category: SettingsCategory
    var keywords = ""

    var id: String { title }

    static let all = [
        SettingsItem(title: "Keep on Top", category: .general, keywords: "float pin window always"),
        SettingsItem(title: "Mini Player", category: .general, keywords: "compact small window"),
        SettingsItem(title: "Time Display", category: .general, keywords: "remaining total duration counter"),
        SettingsItem(title: "Updates", category: .general, keywords: "beta version check"),
        SettingsItem(title: "Output Device", category: .playback, keywords: "speaker headphones audio sound"),
        SettingsItem(title: "Volume", category: .playback, keywords: "mute loudness sound"),
        SettingsItem(title: "Shuffle", category: .playback, keywords: "random order"),
        SettingsItem(title: "Repeat", category: .playback, keywords: "loop"),
        SettingsItem(title: "Equalizer", category: .playback, keywords: "eq bass treble sound"),
        SettingsItem(title: "Audio Files", category: .files, keywords: "default player open with mp3 flac wav file types finder"),
        SettingsItem(title: "Video Files", category: .files, keywords: "default player open with mp4 mov mkv file types finder")
    ]

    static func matching(_ query: String) -> [SettingsItem] {
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return [] }
        return all.filter { item in
            let text = "\(item.title) \(item.category.title) \(item.keywords)"
            return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }
}

private struct SidebarRow: View {
    let icon: String
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(.white.opacity(isSelected ? 0.14 : (isHovered ? 0.06 : 0)), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(PlayerStore.self) private var store
    let updates: MaclovingUpdates?

    var body: some View {
        @Bindable var store = store
        Section("Window") {
            Toggle("Keep Melo on top of other windows", isOn: $store.isAlwaysOnTop)
            Toggle("Mini player", isOn: $store.isMiniMode)
        }
        Section("Display") {
            Picker("Time under the counter", selection: $store.showRemainingTime) {
                Text("Remaining").tag(true)
                Text("Total").tag(false)
            }
        }
        if let updates {
            UpdateSettings(updates: updates)
        }
    }
}

private struct UpdateSettings: View {
    @ObservedObject var updates: MaclovingUpdates
    @State private var checksAutomatically = false

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $checksAutomatically)
                .onAppear { checksAutomatically = updates.controller.updater.automaticallyChecksForUpdates }
                .onChange(of: checksAutomatically) { _, isOn in
                    updates.controller.updater.automaticallyChecksForUpdates = isOn
                }
            Toggle("Include beta versions", isOn: $updates.betaUpdates)
            LabeledContent("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                Button("Check Now") { updates.checkForUpdates() }
            }
        }
    }
}

// MARK: - Playback

private struct PlaybackSettings: View {
    @Environment(PlayerStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Section("Sound") {
            Picker("Output device", selection: Binding(
                get: { store.deviceManager.selectedDeviceID },
                set: { store.deviceManager.selectDevice($0) }
            )) {
                Text("System Default").tag(AudioOutputDevice.ID?.none)
                ForEach(store.deviceManager.devices) { device in
                    Text(device.name).tag(AudioOutputDevice.ID?.some(device.id))
                }
            }
            LabeledContent("Volume") {
                HStack(spacing: 8) {
                    Slider(value: $store.volume, in: 0...1)
                        .frame(width: 170)
                        .accessibilityLabel("Volume")
                    Text("\(Int((store.volume * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            Toggle("Mute", isOn: $store.isMuted)
            Toggle("Equalizer", isOn: $store.isEQEnabled)
        }
        Section("Queue") {
            Toggle("Shuffle", isOn: $store.isShuffleEnabled)
            Picker("Repeat", selection: $store.repeatMode) {
                Text("Off").tag(RepeatMode.off)
                Text("All tracks").tag(RepeatMode.all)
                Text("One track").tag(RepeatMode.one)
            }
        }
    }
}

// MARK: - Default player

private struct FileSettings: View {
    let player: DefaultPlayer

    var body: some View {
        Section {
            LabeledContent {
                if player.isWorking {
                    ProgressView().controlSize(.small)
                } else if DefaultPlayer.Group.allCases.allSatisfy(player.isDefault) {
                    doneLabel
                } else {
                    Button("Open All with Melo") { claim(DefaultPlayer.Group.allCases) }
                        .buttonStyle(.borderedProminent)
                }
            } label: {
                Text("All supported files")
                Text("Double-clicking them in Finder opens Melo.")
            }
        }
        Section("Choose what to include") {
            row(.audio, title: "Audio files", detail: "MP3, FLAC, WAV, M4A, MIDI, playlists and more")
            row(.video, title: "Video files", detail: "MP4, MOV, MKV and more. Melo plays only the sound.")
        }
        Section {
            if player.canRestore {
                LabeledContent("Go back to the apps you used before") {
                    Button("Restore") { Task { await player.restorePrevious() } }
                }
                .disabled(player.isWorking)
            }
        } footer: {
            Text(player.message ?? "Endings shared with other documents, such as .ts, and copy-protected Books and Music files keep their current app.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { player.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !player.isWorking { player.refresh() }
        }
    }

    private func row(_ group: DefaultPlayer.Group, title: String, detail: String) -> some View {
        LabeledContent {
            if player.isDefault(for: group) {
                doneLabel
            } else {
                Button("Open with Melo") { claim([group]) }
                    .disabled(player.isWorking)
                    .accessibilityLabel("Open \(title.lowercased()) with Melo")
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }

    private var doneLabel: some View {
        Label("Opens in Melo", systemImage: "checkmark.circle.fill")
            .foregroundStyle(MeloTheme.play)
    }

    private func claim(_ groups: [DefaultPlayer.Group]) {
        Task { await player.claim(groups) }
    }
}
