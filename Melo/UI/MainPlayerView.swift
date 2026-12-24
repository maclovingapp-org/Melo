import SwiftUI
import UniformTypeIdentifiers

/// Root of the frameless window: player deck, tab row, then the queue / collections / equalizer panel.
struct MainPlayerView: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    @State private var isDropTargeted = false
    @State private var newCollectionName = ""

    private var isWindowActive: Bool {
        controlActiveState != .inactive
    }

    var body: some View {
        @Bindable var bindableStore = store

        ZStack(alignment: .bottom) {
            MeloTheme.windowBg
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                DeckView()
                if !store.isMiniMode {
                    NavigationTabBar()
                        .transition(.opacity)
                    panel
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }

            // Transient toast feedback with optional inline Undo button
            if let message = store.statusMessage {
                toastPill(message: message, canUndo: store.statusCanUndo)
                    .padding(.bottom, 16)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.94)),
                                removal: .opacity.combined(with: .scale(scale: 0.96))
                            )
                    )
            }

            // Sleek Finder Drag-and-Drop highlight overlay
            if isDropTargeted {
                RoundedRectangle(cornerRadius: MeloTheme.cornerRadius, style: .circular)
                    .strokeBorder(MeloTheme.accent, lineWidth: 2)
                    .background(
                        RoundedRectangle(cornerRadius: MeloTheme.cornerRadius, style: .circular)
                            .fill(Color.black.opacity(0.72))
                    )
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(MeloTheme.accentBright)
                                .shadow(color: MeloTheme.accentGlow, radius: 10)
                            Text("Drop Audio Files, Folders, or Playlists")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(6)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                    .allowsHitTesting(false)
            }
        }
        .hoverTipLayer()
        // Subtle hardware-grade inner rim highlight that softens when window is inactive
        .overlay(
            RoundedRectangle(cornerRadius: MeloTheme.cornerRadius, style: .circular)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isWindowActive ? 0.16 : 0.08),
                            Color.white.opacity(isWindowActive ? 0.05 : 0.03),
                            Color.white.opacity(isWindowActive ? 0.09 : 0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        )
        .clipShape(RoundedRectangle(cornerRadius: MeloTheme.cornerRadius, style: .circular))
        .ignoresSafeArea(.all)
        .preferredColorScheme(.dark)
        .animation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion), value: store.statusMessage)
        .animation(MeloMotion.adaptive(MeloMotion.micro, reduceMotion: reduceMotion), value: isDropTargeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
        .sheet(isPresented: $bindableStore.showSaveCollectionPrompt) {
            saveCollectionSheet
        }
        .modifier(
            WindowStateSync(
                isMiniMode: store.isMiniMode,
                isAlwaysOnTop: store.isAlwaysOnTop
            ) { mini, top in
                MeloAppDelegate.shared?.windowManager.update(isMiniMode: mini, isAlwaysOnTop: top)
            }
        )
    }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: MeloTheme.wellRadius, style: .circular)
        return ZStack {
            switch store.activeTab {
            case .playlist:
                PlaylistView().transition(tabTransition)
            case .collections:
                CollectionsView().transition(tabTransition)
            case .equalizer:
                EqualizerView().transition(tabTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion), value: store.activeTab)
        .background { WellShape(shape).allowsHitTesting(false) }
        .clipShape(shape)
        .padding([.horizontal, .bottom], MeloTheme.inset)
    }

    private var tabTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4))
    }

    private func toastPill(message: String, canUndo: Bool) -> some View {
        HStack(spacing: 10) {
            Text(message)
                .font(MeloFont.mono(11.5, .medium))
                .foregroundStyle(.white)
                .lineLimit(1)

            if canUndo {
                Button {
                    withAnimation(MeloMotion.adaptive(MeloMotion.snappy, reduceMotion: reduceMotion)) {
                        store.undoLastQueueAction()
                    }
                } label: {
                    Text("Undo")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MeloTheme.accentBright)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(MeloTheme.accent.opacity(0.18))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, canUndo ? 8 : 13)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.94))
                .overlay(Capsule(style: .circular).strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
        )
        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
        .allowsHitTesting(canUndo)
    }

    private var saveCollectionSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Current Queue")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)

            TextField("Collection name", text: $newCollectionName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitSaveCollection() }

            HStack {
                Spacer()
                Button("Cancel") {
                    newCollectionName = ""
                    store.showSaveCollectionPrompt = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    commitSaveCollection()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 280)
        .background(MeloTheme.subHeaderBg)
        .preferredColorScheme(.dark)
        .onAppear {
            newCollectionName = ""
        }
    }

    private func commitSaveCollection() {
        let trimmed = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.saveQueueAsCollection(name: trimmed)
        newCollectionName = ""
        store.showSaveCollectionPrompt = false
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        // Files load in any order, so remember where each one belongs
        var loaded: [Int: URL] = [:]

        for (index, provider) in providers.enumerated() {
            if provider.canLoadObject(ofClass: URL.self) {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url {
                        lock.lock()
                        loaded[index] = url
                        lock.unlock()
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) {
            let urls = loaded.sorted { $0.key < $1.key }.map(\.value)
            if !urls.isEmpty {
                store.importURLs(urls, replaceQueue: false, autoPlay: store.tracks.isEmpty)
            }
        }
        return true
    }
}
