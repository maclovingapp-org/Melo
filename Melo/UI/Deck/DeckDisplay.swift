import SwiftUI

/// Backlit display: window keys, playback state, artwork, title, artist and counter.
struct DeckDisplay: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showInfo = false
    @State private var showsVolume = false
    @State private var volumeTask: Task<Void, Never>?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MeloTheme.wellRadius - 3, style: .circular)
        VStack(spacing: 0) {
            statusRow
                .frame(height: 24)
                .padding(.horizontal, 5)
                .padding(.top, 6)
            Spacer(minLength: 0)
            trackRow
                .padding(.horizontal, 11)
                .padding(.bottom, 12)
                .shadow(color: .black.opacity(0.6), radius: 2)
        }
        .background {
            backlight
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.06), MeloTheme.displayLight.opacity(0.35)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
                )
                .allowsHitTesting(false)
        }
        .onChange(of: store.volume) { flashVolume() }
        .onChange(of: store.isMuted) { flashVolume() }
    }

    // MARK: - Backlight

    private var backlight: some View {
        ZStack {
            Color(white: 0.075)
            SpectrumLight()
            if store.isPlaying {
                RadialGradient(
                    colors: [MeloTheme.play.opacity(0.45), .clear],
                    center: UnitPoint(x: 0.1, y: 0.1), startRadius: 0, endRadius: 60
                )
            }
        }
    }

    // MARK: - Status line

    private var status: String {
        if showsVolume { return store.isMuted ? "MUTED" : "VOL \(Int((store.volume * 100).rounded()))" }
        if store.currentTrack == nil { return "READY" }
        if store.isPlaying { return "PLAY" }
        return store.currentTime > 0 ? "PAUSE" : "STOP"
    }

    private func flashVolume() {
        showsVolume = true
        volumeTask?.cancel()
        volumeTask = Task {
            try? await Task.sleep(for: .milliseconds(1_100))
            if !Task.isCancelled { showsVolume = false }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 5) {
            DisplayKey(icon: "xmark", help: "Close Window") {
                MeloAppDelegate.shared?.windowManager.window?.close()
            }

            HStack(spacing: 5) {
                Circle()
                    .fill(store.isPlaying ? MeloTheme.play : Color(white: 0.45))
                    .frame(width: 8.5, height: 8.5)
                    .shadow(color: store.isPlaying ? MeloTheme.play : .clear, radius: 4)
                Text(status)
                    .font(MeloFont.mono(12.5, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
            }
            .allowsHitTesting(false)

            Spacer(minLength: 4)

            if let track = store.currentTrack {
                formatLabels(track)
            }

            HStack(spacing: 0) {
                DisplayKey(
                    icon: store.isAlwaysOnTop ? "pin.fill" : "pin",
                    isOn: store.isAlwaysOnTop,
                    help: store.isAlwaysOnTop ? "Unpin Window (⌥⌘T)" : "Float on Top (⌥⌘T)"
                ) {
                    store.isAlwaysOnTop.toggle()
                    MeloHaptics.generic()
                }
                DisplayKey(
                    icon: store.isMiniMode ? "chevron.down" : "chevron.up",
                    help: store.isMiniMode ? "Expand Player (⌘M)" : "Mini-Player Mode (⌘M)"
                ) {
                    withAnimation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion)) {
                        store.isMiniMode.toggle()
                    }
                    MeloHaptics.generic()
                }
            }
        }
    }

    private func formatLabels(_ track: Track) -> some View {
        HStack(spacing: 6) {
            Text(track.rateAndDepthLabel)
                .font(MeloFont.mono(11, .medium))
                .foregroundStyle(.white.opacity(0.6))
            Text(track.codecName.uppercased())
                .font(MeloFont.mono(10.5, .semibold))
                .foregroundStyle(track.isLossless ? Color.black : .white)
                .padding(.horizontal, 4)
                .frame(height: 15)
                .background {
                    if track.isLossless {
                        Rectangle().fill(.white)
                    } else {
                        Rectangle().strokeBorder(.white.opacity(0.7), lineWidth: 1)
                    }
                }
        }
        .lineLimit(1)
        .fixedSize()
        .hoverTip(track.techSpecSegments.joined(separator: " · "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Audio format: \(track.techSpecSegments.joined(separator: ", "))")
    }

    // MARK: - Track line

    private var trackRow: some View {
        HStack(spacing: 11) {
            if store.currentTrack != nil {
                artworkKey
            }
            titleBlock
                .frame(maxWidth: .infinity, alignment: .leading)
            DeckCounter()
        }
        .frame(height: 60)
    }

    private var artworkKey: some View {
        let shape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
        return Button { showInfo.toggle() } label: {
            Group {
                if let artwork = store.currentArtwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.black.opacity(0.35)
                        Image(systemName: "music.note")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
            .contentShape(shape)
        }
        .buttonStyle(DeckPressStyle())
        .hoverTip("Artwork and Track Info")
        .accessibilityLabel("Artwork and track info")
        .popover(isPresented: $showInfo, arrowEdge: .bottom) {
            TrackInfoPopover().environment(store)
        }
    }

    @ViewBuilder
    private var titleBlock: some View {
        if let track = store.currentTrack {
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: track.title, font: .system(size: 18, weight: .semibold), color: .white, tracking: 0)
                    .frame(height: 24)
                if !track.artist.isEmpty {
                    Text(track.artist)
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(track.artist.isEmpty ? track.title : "\(track.title) by \(track.artist)")
        } else {
            Text("DROP AUDIO FILES")
                .font(MeloFont.mono(13, .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .allowsHitTesting(false)
        }
    }
}

/// Small borderless key printed on the display.
private struct DisplayKey: View {
    let icon: String
    var isOn = false
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isOn ? MeloTheme.accentBright : .white.opacity(isHovered ? 1 : 0.6))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white.opacity(isHovered ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(DeckPressStyle())
        .onHover { isHovered = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
    }
}

/// Split out so only the digits redraw while playing.
private struct DeckCounter: View {
    @Environment(PlayerStore.self) private var store

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(Track.formatDeckTime(store.displayTime))
                .font(MeloFont.counter)
                .tracking(-1.2)
                .foregroundStyle(.white.opacity(store.currentTrack == nil ? 0.45 : 1))
                .accessibilityLabel("Elapsed time")
                .accessibilityValue(Track.formatTime(store.displayTime))
            if store.currentTrack != nil {
                Button { store.showRemainingTime.toggle() } label: {
                    Text(secondaryLabel)
                        .font(MeloFont.mono(14, .medium))
                        .foregroundStyle(.white)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverTip(store.showRemainingTime ? "Show Total Time" : "Show Remaining Time")
                .accessibilityLabel(store.showRemainingTime ? "Remaining time" : "Total time")
                .accessibilityValue(secondaryLabel)
            }
        }
        .fixedSize()
    }

    private var secondaryLabel: String {
        store.showRemainingTime
            ? "-" + Track.formatTime(max(0, store.displayDuration - store.displayTime))
            : Track.formatTime(store.displayDuration)
    }
}
