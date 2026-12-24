import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Refined Playlist / Queue view with gliding active highlight, real audio-reactive bars,
/// hover format micro-badges, scroll edge fade masks, and full keyboard/VoiceOver support.
struct PlaylistView: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var activeRowNamespace

    @State private var hoveredTrackID: UUID?
    @State private var draggedTrackID: UUID?
    @State private var listHeight: CGFloat = 0
    @State private var panelHeight: CGFloat = 0
    @FocusState private var searchFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if store.isSearchVisible {
                searchBar
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }

            if store.tracks.isEmpty {
                emptyPlaylistView
            } else if store.filteredTracks.isEmpty {
                noSearchResultsView
            } else {
                trackListView
            }
        }
        .onChange(of: store.isSearchVisible) { _, visible in
            if visible {
                searchFieldFocused = true
            }
        }
    }

    // MARK: - Inline Search Bar

    private var searchBar: some View {
        @Bindable var bindableStore = store

        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MeloTheme.textSecondary)

            TextField("Filter title, artist, album, format…", text: $bindableStore.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(.white)
                .focused($searchFieldFocused)

            if !store.searchQuery.isEmpty {
                Text("\(store.filteredTracks.count)/\(store.tracks.count)")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(MeloTheme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .circular).fill(Color.white.opacity(0.08)))

                Button {
                    withAnimation(MeloMotion.micro) {
                        store.searchQuery = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MeloTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search query")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background { RaisedShape(Capsule(style: .circular)) }
        .padding([.horizontal, .top], 5)
        .padding(.bottom, 2)
    }

    // MARK: - Track List

    private var trackListView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 1) {
                    ForEach(Array(store.filteredTracks.enumerated()), id: \.element.id) { idx, track in
                        let originalIndex = store.searchQuery.isEmpty ? idx : store.tracks.firstIndex(where: { $0.id == track.id }) ?? idx
                        TrackRowView(
                            track: track,
                            displayNumber: originalIndex + 1,
                            isActive: track.id == store.currentTrackID,
                            isSelected: track.id == store.selectedTrackID,
                            isHovered: track.id == hoveredTrackID,
                            isPlaying: store.isPlaying,
                            reduceMotion: reduceMotion,
                            activeRowNamespace: activeRowNamespace,
                            onSelect: { store.selectedTrackID = track.id },
                            onPlay: {
                                withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
                                    store.playTrack(track)
                                }
                            },
                            onPlayNext: { store.playNext(track) },
                            onRemove: {
                                withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
                                    store.removeTrack(track)
                                }
                            },
                            onAddToCollection: { colID in store.addTrack(track, to: colID) },
                            collections: store.collections
                        )
                        .id(track.id)
                        .onHover { hovering in
                            withAnimation(MeloMotion.micro) {
                                if hovering {
                                    hoveredTrackID = track.id
                                } else if hoveredTrackID == track.id {
                                    hoveredTrackID = nil
                                }
                            }
                        }
                        .onDrag {
                            draggedTrackID = track.id
                            return NSItemProvider(object: track.id.uuidString as NSString)
                        }
                        .onDrop(
                            of: [UTType.text],
                            delegate: TrackReorderDropDelegate(
                                targetTrackID: track.id,
                                draggedTrackID: $draggedTrackID,
                                store: store
                            )
                        )
                    }

                    playlistFooter
                }
                .padding(.horizontal, 5)
                .padding(.top, 5)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
            .onChange(of: listHeight > panelHeight + 1, initial: true) { _, overflows in
                store.isQueueScrollable = overflows
            }
            .onDisappear { store.isQueueScrollable = false }
            .scrollIndicators(.hidden)
            .mask(ScrollEdgeFadeMask(topHeight: 0, bottomHeight: 22))
            .onChange(of: store.scrollToCurrentTrigger) { _, _ in
                if let currentID = store.currentTrackID {
                    withAnimation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(currentID, anchor: .center)
                    }
                }
            }
            .onChange(of: store.scrollToSelectedTrigger) { _, _ in
                if let selID = store.selectedTrackID {
                    withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(selID, anchor: .center)
                    }
                }
            }
        }
    }

    private var playlistFooter: some View {
        HStack(spacing: 6) {
            Text("\(store.tracks.count) \(store.tracks.count == 1 ? "track" : "tracks")")
            Text("·")
            Text(Track.formatTime(store.totalPlaylistDuration))
            if store.isShuffleEnabled {
                Text("·")
                Image(systemName: "shuffle")
            }
            if store.repeatMode != .off {
                Text("·")
                Image(systemName: store.repeatMode.iconName)
            }
        }
        .font(MeloFont.rowMeta)
        .foregroundStyle(MeloTheme.textMuted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    // MARK: - Empty & No Results States

    private var emptyPlaylistView: some View {
        let formatChips = ["FLAC", "ALAC", "DSD", "MIDI", "WMA", "MP3"]

        return VStack(spacing: 16) {
            Spacer()

            VStack(spacing: 8) {
                Text("Drop audio files or folders")
                    .font(MeloFont.mono(14, .medium))
                    .foregroundStyle(MeloTheme.textPrimary)

                HStack(spacing: 5) {
                    ForEach(formatChips, id: \.self) { fmt in
                        Text(fmt)
                            .font(MeloFont.mono(9.5, .semibold))
                            .foregroundStyle(MeloTheme.textSecondary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                                    )
                            )
                    }
                }
            }

            VStack(spacing: 8) {
                Button {
                    store.openFilePicker()
                } label: {
                    Text("ADD MUSIC")
                        .font(MeloFont.mono(12, .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 22)
                        .frame(height: 33)
                        .background(Capsule(style: .circular).fill(Color(white: 0.94)))
                        .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(DeckPressStyle())

                Text("⌘O to browse or drag from Finder")
                    .font(MeloFont.mono(10.5))
                    .foregroundStyle(MeloTheme.textMuted)
            }
            .padding(.top, 2)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noSearchResultsView: some View {
        VStack(spacing: 10) {
            Spacer()
            Text("No tracks matching \"\(store.searchQuery)\"")
                .font(MeloFont.mono(12.5))
                .foregroundStyle(MeloTheme.textSecondary)
            Button("Clear Filter") {
                withAnimation(MeloMotion.micro) {
                    store.searchQuery = ""
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MeloTheme.textPrimary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Only this view follows the sound levels. Read in the list, they made every row draw again 30 times a second.
private struct LiveEqBars: View {
    @Environment(PlayerStore.self) private var store
    let isPlaying: Bool

    var body: some View {
        AnimatedEqBars(isPlaying: isPlaying, levels: store.audioLevels, color: MeloTheme.playOnLight)
    }
}

// MARK: - Track Row

private struct TrackRowView: View {
    let track: Track
    let displayNumber: Int
    let isActive: Bool
    let isSelected: Bool
    let isHovered: Bool
    let isPlaying: Bool
    let reduceMotion: Bool
    let activeRowNamespace: Namespace.ID
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onPlayNext: () -> Void
    let onRemove: () -> Void
    let onAddToCollection: (UUID) -> Void
    let collections: [SavedCollection]

    private var titleText: some View {
        Text(track.title)
            .font(isActive ? MeloFont.rowTitleActive : MeloFont.rowTitle)
            .foregroundStyle(isActive ? MeloTheme.activeRowPrimary : MeloTheme.textPrimary)
            .lineLimit(1)
    }

    private var artistText: some View {
        Text(track.artist)
            .font(MeloFont.rowArtist)
            .foregroundStyle(isActive ? MeloTheme.activeRowSecondary : MeloTheme.textSecondary)
            .lineLimit(1)
    }

    var body: some View {
        HStack(spacing: 9) {
            // Left column: live audio-reactive EQ bars / hover play trigger / track index
            ZStack {
                if isActive {
                    LiveEqBars(isPlaying: isPlaying)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
                } else if isHovered {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(MeloTheme.textPrimary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.85)))
                } else {
                    Text("\(displayNumber)")
                        .font(MeloFont.rowMeta)
                        .foregroundStyle(MeloTheme.textMuted)
                        .transition(.opacity)
                }
            }
            .frame(width: 26, alignment: .center)

            // Title + inline artist; the artist is dropped when only a sliver of it would fit
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    titleText
                    if !track.artist.isEmpty { artistText }
                }
                if !track.artist.isEmpty {
                    HStack(spacing: 7) {
                        titleText.layoutPriority(1)
                        artistText.frame(minWidth: 44, idealWidth: 44, maxWidth: .infinity, alignment: .leading)
                    }
                }
                titleText
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Subtle hover format pill so audiophiles can scan codecs without resting clutter
            if isHovered && !track.codecName.isEmpty {
                Text(track.codecName)
                    .font(MeloFont.mono(9.5, .semibold))
                    .foregroundStyle(
                        isActive
                            ? (track.isLossless ? MeloTheme.accent : MeloTheme.activeRowSecondary)
                            : MeloTheme.textPrimary
                    )
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isActive ? Color.black.opacity(0.07) : Color.white.opacity(0.08))
                    )
                    .transition(.opacity)
                    .fixedSize()
            }

            // Right-aligned tabular duration
            Text(track.formattedDuration)
                .font(MeloFont.rowMeta)
                .foregroundStyle(isActive ? MeloTheme.activeRowSecondary : MeloTheme.textSecondary)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background {
            let shape = Capsule(style: .circular)
            if isActive {
                Group {
                    if reduceMotion {
                        shape.fill(MeloTheme.activeRowBg)
                    } else {
                        shape
                            .fill(MeloTheme.activeRowBg)
                            .matchedGeometryEffect(id: "activeTrackHighlight", in: activeRowNamespace)
                    }
                }
            } else if isSelected {
                shape.fill(MeloTheme.rowSelectedBg)
            } else if isHovered {
                shape.fill(MeloTheme.rowHoverBg)
            } else {
                Color.clear
            }
        }
        .zIndex(isActive ? 1 : 0)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(track.title)\(track.artist.isEmpty ? "" : " by \(track.artist)"), \(track.codecName), \(track.formattedDuration)\(isActive ? ", now playing" : "")")
        .onTapGesture(count: 2) {
            onPlay()
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            Button("Play Now") { onPlay() }
            Button("Play Next") { onPlayNext() }
            Divider()
            if !collections.isEmpty {
                Menu("Add to Collection") {
                    ForEach(collections) { col in
                        Button(col.name) {
                            onAddToCollection(col.id)
                        }
                    }
                }
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([track.url])
            }
            Divider()
            Button("Remove from Playlist", role: .destructive) { onRemove() }
        }
    }
}

// MARK: - Drag-to-Reorder Delegate

@MainActor
private struct TrackReorderDropDelegate: DropDelegate {
    let targetTrackID: UUID
    @Binding var draggedTrackID: UUID?
    let store: PlayerStore

    func dropEntered(info: DropInfo) {
        guard let draggedID = draggedTrackID, draggedID != targetTrackID else { return }
        withAnimation(MeloMotion.snappy) {
            store.moveTrack(from: draggedID, to: targetTrackID)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedTrackID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
