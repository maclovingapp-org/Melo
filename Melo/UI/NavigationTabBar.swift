import SwiftUI

/// One row under the deck: tab keys on the left, actions of the open tab on the right.
struct NavigationTabBar: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabNamespace
    @State private var hoveredTab: PlayerTab?

    var body: some View {
        HStack(spacing: 8) {
            tabKeys
            Spacer(minLength: 4)
            contextualActions
        }
        .padding(.leading, MeloTheme.inset)
        .padding(.trailing, MeloTheme.inset + 4)
        .frame(height: 30)
        .padding(.bottom, MeloTheme.inset)
        .background(WindowDragBackground())
    }

    // MARK: - Tab keys

    private var tabKeys: some View {
        HStack(spacing: 2) {
            tabKey(.playlist, icon: "music.note.list", title: "QUEUE", help: "Playlist Queue (⌘1)",
                   showsDot: store.isPlaying && store.activeTab != .playlist)
            tabKey(.collections, icon: "square.stack", title: "COLLECTIONS", help: "Saved Collections (⌘2)", showsDot: false)
            tabKey(.equalizer, icon: "slider.vertical.3", title: "EQ", help: "10-Band Equalizer (⌘3)",
                   showsDot: store.isEQEnabled && store.activeTab != .equalizer)
        }
        .padding(3)
        .background { WellShape(Capsule(style: .circular)).allowsHitTesting(false) }
    }

    private func tabKey(_ tab: PlayerTab, icon: String, title: String, help: String, showsDot: Bool) -> some View {
        let isSelected = store.activeTab == tab
        return Button {
            withAnimation(MeloMotion.adaptive(MeloMotion.tabGlide, reduceMotion: reduceMotion)) {
                store.activeTab = tab
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .overlay(alignment: .topTrailing) {
                        if showsDot {
                            Circle().fill(MeloTheme.accentBright).frame(width: 4, height: 4).offset(x: 4, y: -2)
                        }
                    }
                if isSelected {
                    Text(title)
                        .font(MeloFont.legend)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(isSelected || hoveredTab == tab ? MeloTheme.textPrimary : MeloTheme.textMuted)
            .padding(.horizontal, isSelected ? 10 : 9)
            .frame(height: 24)
            .background {
                if isSelected {
                    RaisedShape(Capsule(style: .circular))
                        .matchedGeometryEffect(id: "selectedTab", in: tabNamespace)
                }
            }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredTab = tab } else if hoveredTab == tab { hoveredTab = nil }
        }
        .hoverTip(help)
        .accessibilityLabel(title.capitalized)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Contextual Right Controls

    @ViewBuilder
    private var contextualActions: some View {
        switch store.activeTab {
        case .playlist:
            HStack(spacing: 6) {
                if store.isQueueScrollable {
                    NavCircularIconButton(
                        icon: "scope",
                        help: "Scroll to Playing Track (⌘L)",
                        disabled: store.currentTrackID == nil
                    ) {
                        store.jumpToCurrentTrack()
                    }
                    .transition(.opacity)
                }

                NavCircularIconButton(
                    icon: "plus",
                    help: "Add Audio Files or Folders (⌘O)",
                    disabled: false
                ) {
                    store.openFilePicker()
                }

                NavCircularIconButton(
                    icon: "trash",
                    help: "Clear Playlist (⌘K)",
                    disabled: store.tracks.isEmpty
                ) {
                    withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
                        store.clearPlaylist()
                    }
                }
            }
            .animation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion), value: store.isQueueScrollable)
            .transition(.opacity)

        case .collections:
            Button {
                store.showSaveCollectionPrompt = true
            } label: {
                Text("SAVE QUEUE")
                    .font(MeloFont.legend)
                    .foregroundStyle(MeloTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background { RaisedShape(Capsule(style: .circular)) }
                    .contentShape(Capsule(style: .circular))
            }
            .buttonStyle(DeckPressStyle())
            .disabled(store.tracks.isEmpty)
            .hoverTip("Save Queue as a Collection")
            .accessibilityHint("Saves the current queue as a collection")
            .transition(.opacity)

        case .equalizer:
            eqContextualControls
                .transition(.opacity)
        }
    }

    private var eqContextualControls: some View {
        @Bindable var bindableStore = store

        return HStack(spacing: 8) {
            Menu {
                ForEach(EQPreset.builtIn) { preset in
                    Button {
                        withAnimation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion)) {
                            store.applyEQPreset(preset)
                        }
                        MeloHaptics.generic()
                    } label: {
                        if store.selectedEQPresetID == preset.id {
                            Label(preset.name, systemImage: "checkmark")
                        } else {
                            Text(preset.name)
                        }
                    }
                }
                Divider()
                Button("Reset to Flat") {
                    withAnimation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion)) {
                        store.resetEQ()
                    }
                    MeloHaptics.alignment()
                }
            } label: {
                Text(activeEQPresetName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MeloTheme.textPrimary)
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background { RaisedShape(Capsule(style: .circular)) }
            .hoverTip("Choose Equalizer Preset")

            Toggle("", isOn: $bindableStore.isEQEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(MeloTheme.accent)
                .labelsHidden()
                .hoverTip(store.isEQEnabled ? "Disable Equalizer" : "Enable Equalizer")
                .accessibilityLabel("Equalizer Enabled")
        }
    }

    private var activeEQPresetName: String {
        if let match = EQPreset.builtIn.first(where: { $0.id == store.selectedEQPresetID }) {
            return match.name
        }
        return "Custom"
    }
}

private struct NavCircularIconButton: View {
    let icon: String
    let help: String
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHovered ? MeloTheme.textPrimary : MeloTheme.textSecondary)
                .frame(width: 26, height: 26)
                .background {
                    RaisedShape(Circle())
                        .overlay(Circle().fill(.white.opacity(isHovered ? 0.08 : 0)))
                }
                .contentShape(Circle())
        }
        .buttonStyle(DeckPressStyle())
        .disabled(disabled)
        .hoverTip(help)
        .accessibilityLabel(help)
        .onHover { isHovered = $0 }
    }
}
