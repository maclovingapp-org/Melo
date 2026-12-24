import SwiftUI

/// Compact player deck: display with a spectrum backlight, waveform strip, transport keys.
/// Follows the window width (320-480 pt) at a fixed 223 pt height.
struct DeckView: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showOptions = false

    var body: some View {
        VStack(spacing: MeloTheme.inset) {
            displayWell
                .frame(height: 119)
            WaveformStrip()
                .frame(height: 34)
            transportRow
                .frame(height: 46)
        }
        .padding(MeloTheme.inset)
        .frame(height: MeloTheme.miniHeight)
        .background(WindowDragBackground())
        .overlay {
            VolumeScrollOverlay { store.adjustVolume(by: $0) }
        }
    }

    private var displayWell: some View {
        DeckDisplay()
        .padding(3)
        .background {
            WellShape(RoundedRectangle(cornerRadius: MeloTheme.wellRadius, style: .circular))
                .allowsHitTesting(false)
        }
    }

    // MARK: - Transport

    private var transportRow: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                RoundKey(icon: "ellipsis", isOn: showOptions, showsDot: store.isMuted, help: "Volume, Output Device and Options") {
                    showOptions.toggle()
                }
                .popover(isPresented: $showOptions, arrowEdge: .bottom) {
                    OptionsPopover().environment(store)
                }

                RoundKey(icon: "shuffle", isOn: store.isShuffleEnabled, help: "Shuffle (⌥⌘S)") {
                    store.toggleShuffle()
                }
                .accessibilityValue(store.isShuffleEnabled ? "On" : "Off")
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                GlassBall(size: 38, tint: nil, help: "Previous Track (⌘←)") { store.previousTrack() } icon: {
                    Image(systemName: "backward.fill").font(.system(size: 13, weight: .semibold))
                }
                GlassBall(size: 46, tint: MeloTheme.play, iconColor: .black.opacity(0.85), help: store.isPlaying ? "Pause (Space)" : "Play (Space)") {
                    store.togglePlayPause()
                } icon: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                GlassBall(size: 38, tint: nil, help: "Next Track (⌘→)") { store.nextTrack() } icon: {
                    Image(systemName: "forward.fill").font(.system(size: 13, weight: .semibold))
                }
            }
            .disabled(store.tracks.isEmpty)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                RoundKey(
                    icon: store.repeatMode == .one ? "repeat.1" : "repeat",
                    isOn: store.repeatMode != .off,
                    help: "Repeat: \(store.repeatMode.label) (⌘R)"
                ) {
                    store.cycleRepeatMode()
                }

                RoundKey(icon: "magnifyingglass", isOn: store.isSearchVisible, help: "Search Playlist (⌘F)") {
                    toggleSearch()
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private func toggleSearch() {
        withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
            // From the deck alone or another tab, the key always opens search.
            let opening = store.isMiniMode || store.activeTab != .playlist || !store.isSearchVisible
            store.isMiniMode = false
            store.activeTab = .playlist
            store.isSearchVisible = opening
            if !opening { store.searchQuery = "" }
        }
    }
}
