import SwiftUI
import AppKit

/// Saved Playlists ("Collections") view with smooth spring transitions and geometry-safe blurred album-art banner.
struct CollectionsView: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var renamingCollection: SavedCollection?
    @State private var renameText = ""
    @State private var hoveredCollectionID: UUID?
    @State private var hoveredDetailTrackID: UUID?

    private var selectedCollection: SavedCollection? {
        guard let id = store.selectedCollectionID else { return nil }
        return store.collections.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            if let collection = selectedCollection {
                collectionDetailView(collection)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .trailing).combined(with: .opacity)
                            )
                    )
            } else {
                collectionListView
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion), value: store.selectedCollectionID)
        .sheet(item: $renamingCollection) { col in
            renameCollectionSheet(col)
        }
    }

    // MARK: - Collections List

    private var collectionListView: some View {
        Group {
            if store.collections.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.04))
                            .frame(width: 62, height: 62)
                        Image(systemName: "music.note.house")
                            .font(.system(size: 28, weight: .ultraLight))
                            .foregroundStyle(MeloTheme.textSecondary)
                    }
                    Text("No Saved Collections")
                        .font(MeloFont.mono(14, .medium))
                        .foregroundStyle(MeloTheme.textPrimary)
                    Text("Save your current queue to quickly recall playlists anytime.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(MeloTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 2) {
                        ForEach(store.collections) { col in
                            collectionListRow(col)
                        }
                    }
                    .padding(.horizontal, 5)
                    .padding(.top, 5)
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .mask(ScrollEdgeFadeMask(topHeight: 6, bottomHeight: 16))
            }
        }
    }

    private func collectionListRow(_ col: SavedCollection) -> some View {
        let cover = firstArtwork(in: col)
        let isHovered = hoveredCollectionID == col.id

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                if let cover {
                    Image(nsImage: cover)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 14, weight: .light))
                        .foregroundStyle(MeloTheme.textSecondary)
                }
            }
            .frame(width: 38, height: 38)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(col.name)
                    .font(MeloFont.rowTitle)
                    .foregroundStyle(MeloTheme.textPrimary)
                    .lineLimit(1)

                Text("\(col.tracks.count) \(col.tracks.count == 1 ? "track" : "tracks") · \(Track.formatTime(col.totalDuration))")
                    .font(MeloFont.rowMeta)
                    .foregroundStyle(MeloTheme.textSecondary)
            }

            Spacer()

            Button {
                withAnimation(MeloMotion.snappy) {
                    store.loadCollection(col, startingAt: 0, append: false)
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(MeloTheme.textPrimary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isHovered ? Color.white.opacity(0.14) : Color.clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hoverTip("Play Collection")

            Image(systemName: "chevron.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isHovered ? MeloTheme.textPrimary : MeloTheme.textMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 7, style: .circular).fill(isHovered ? MeloTheme.rowHoverBg : .clear))
        .contentShape(Rectangle())
        .onHover { h in
            withAnimation(MeloMotion.micro) {
                hoveredCollectionID = h ? col.id : (hoveredCollectionID == col.id ? nil : hoveredCollectionID)
            }
        }
        .onTapGesture {
            withAnimation(MeloMotion.smooth) {
                store.selectedCollectionID = col.id
            }
        }
        .contextMenu {
            Button("Play Collection") { store.loadCollection(col, startingAt: 0, append: false) }
            Button("Append to Queue") { store.loadCollection(col, startingAt: 0, append: true) }
            Divider()
            Button("Rename…") {
                renameText = col.name
                renamingCollection = col
            }
            Button("Export as M3U8…") {
                store.exportTracks(col.tracks, defaultName: col.name, asPLS: false)
            }
            Divider()
            Button("Delete Collection", role: .destructive) {
                withAnimation(MeloMotion.snappy) {
                    store.deleteCollection(col)
                }
            }
        }
    }

    // MARK: - Collection Detail Banner

    private func collectionDetailView(_ col: SavedCollection) -> some View {
        let cover = firstArtwork(in: col)

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(MeloMotion.adaptive(MeloMotion.smooth, reduceMotion: reduceMotion)) {
                        store.selectedCollectionID = nil
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 26, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Collections")

                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.35))
                    if let cover {
                        Image(nsImage: cover)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 24, weight: .ultraLight))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.5), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 3) {
                    Text(col.primarySubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                    Text(col.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Menu {
                    Button("Play All") { store.loadCollection(col, startingAt: 0, append: false) }
                    Button("Append to Queue") { store.loadCollection(col, startingAt: 0, append: true) }
                    Divider()
                    Button("Rename…") {
                        renameText = col.name
                        renamingCollection = col
                    }
                    Button("Export M3U8…") {
                        store.exportTracks(col.tracks, defaultName: col.name, asPLS: false)
                    }
                    Divider()
                    Button("Delete Collection", role: .destructive) {
                        store.deleteCollection(col)
                    }
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: 90)
            .background {
                GeometryReader { geo in
                    ZStack {
                        LinearGradient(
                            colors: [
                                MeloTheme.displayGlow,
                                Color(white: 0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        if let cover {
                            Image(nsImage: cover)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                                .blur(radius: 26)
                                .opacity(0.45)
                        }

                        Color.black.opacity(0.28)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: MeloTheme.wellRadius - 5, style: .circular))
            .padding(5)

            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(col.tracks.enumerated()), id: \.element.id) { idx, track in
                        let hovered = hoveredDetailTrackID == track.id
                        HStack(spacing: 10) {
                            ZStack {
                                if hovered {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(MeloTheme.textPrimary)
                                } else {
                                    Text("\(idx + 1)")
                                        .font(MeloFont.rowMeta)
                                        .foregroundStyle(MeloTheme.textMuted)
                                }
                            }
                            .frame(width: 24, alignment: .center)

                            Text(track.title)
                                .font(MeloFont.rowTitle)
                                .foregroundStyle(MeloTheme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer()

                            Text(track.formattedDuration)
                                .font(MeloFont.rowMeta)
                                .foregroundStyle(MeloTheme.textSecondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule(style: .circular).fill(hovered ? MeloTheme.rowHoverBg : .clear))
                        .contentShape(Rectangle())
                        .onHover { h in
                            withAnimation(MeloMotion.micro) {
                                hoveredDetailTrackID = h ? track.id : (hoveredDetailTrackID == track.id ? nil : hoveredDetailTrackID)
                            }
                        }
                        .onTapGesture(count: 2) {
                            store.loadCollection(col, startingAt: idx, append: false)
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .mask(ScrollEdgeFadeMask(topHeight: 6, bottomHeight: 16))
        }
    }

    private func firstArtwork(in collection: SavedCollection) -> NSImage? {
        for track in collection.tracks where track.hasArtwork {
            if let img = store.artwork(for: track.url) {
                return img
            }
        }
        return nil
    }

    // MARK: - Dialogs

    private func renameCollectionSheet(_ col: SavedCollection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Collection")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)

            TextField("Collection name", text: $renameText)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    store.renameCollection(col.id, newName: renameText)
                    renamingCollection = nil
                }

            HStack {
                Spacer()
                Button("Cancel") { renamingCollection = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Rename") {
                    store.renameCollection(col.id, newName: renameText)
                    renamingCollection = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 280)
        .background(MeloTheme.subHeaderBg)
        .preferredColorScheme(.dark)
    }
}
