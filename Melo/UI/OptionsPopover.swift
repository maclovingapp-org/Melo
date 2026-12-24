import SwiftUI
import CoreAudio

/// Volume, play modes, output device and queue actions.
struct OptionsPopover: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var bindableStore = store

        return VStack(alignment: .leading, spacing: 12) {
            // Volume slider row
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("VOLUME")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MeloTheme.textSecondary)
                        .tracking(0.8)
                    Spacer()
                    Text(store.isMuted ? "Muted" : "\(Int(store.volume * 100))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(store.isMuted ? MeloTheme.accentBright : MeloTheme.textPrimary)
                        .contentTransition(.numericText())
                }

                HStack(spacing: 8) {
                    Button {
                        withAnimation(MeloMotion.micro) {
                            store.toggleMute()
                        }
                    } label: {
                        Image(systemName: store.isMuted || store.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(store.isMuted ? MeloTheme.accentBright : MeloTheme.textPrimary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Slider(value: $bindableStore.volume, in: 0...1)
                        .tint(MeloTheme.accent)
                        .controlSize(.small)
                }
            }

            Divider().overlay(MeloTheme.hairlineLight)

            // Shuffle & Repeat controls
            HStack(spacing: 8) {
                modeTogglePill(
                    icon: "shuffle",
                    title: "Shuffle",
                    isActive: store.isShuffleEnabled
                ) {
                    withAnimation(MeloMotion.snappy) {
                        store.toggleShuffle()
                    }
                }

                modeTogglePill(
                    icon: store.repeatMode.iconName,
                    title: store.repeatMode == .off ? "Repeat" : (store.repeatMode == .all ? "All" : "One"),
                    isActive: store.repeatMode != .off
                ) {
                    withAnimation(MeloMotion.snappy) {
                        store.cycleRepeatMode()
                    }
                }
            }

            Divider().overlay(MeloTheme.hairlineLight)

            // Audio Output Device selector
            VStack(alignment: .leading, spacing: 5) {
                Text("AUDIO OUTPUT")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MeloTheme.textSecondary)
                    .tracking(0.8)

                outputDeviceButton(title: "System Default", deviceID: nil, isSelected: store.deviceManager.selectedDeviceID == nil)

                ForEach(store.deviceManager.devices) { device in
                    outputDeviceButton(
                        title: device.name + (device.isDefault ? " (Default)" : ""),
                        deviceID: device.id,
                        isSelected: store.deviceManager.selectedDeviceID == device.id
                    )
                }
            }

            Divider().overlay(MeloTheme.hairlineLight)

            // Playlist & Window Quick Actions
            VStack(alignment: .leading, spacing: 2) {
                popoverActionRow(icon: "plus.circle", title: "Add Files or Folders…") {
                    dismiss()
                    store.openFilePicker()
                }
                popoverActionRow(icon: "folder.badge.plus", title: "Save Queue as Collection…", disabled: store.tracks.isEmpty) {
                    dismiss()
                    store.showSaveCollectionPrompt = true
                }
                popoverActionRow(icon: "square.and.arrow.up", title: "Export Playlist (M3U8)…", disabled: store.tracks.isEmpty) {
                    dismiss()
                    store.exportCurrentPlaylist(asPLS: false)
                }
                popoverActionRow(icon: "doc.text", title: "Export Playlist (PLS)…", disabled: store.tracks.isEmpty) {
                    dismiss()
                    store.exportCurrentPlaylist(asPLS: true)
                }
                popoverActionRow(icon: store.isAlwaysOnTop ? "pin.fill" : "pin", title: store.isAlwaysOnTop ? "Unpin Window" : "Float Always on Top") {
                    store.isAlwaysOnTop.toggle()
                }
                popoverActionRow(icon: "gearshape", title: "Settings…") {
                    dismiss()
                    MeloAppDelegate.shared?.openSettings()
                }
            }
        }
        .padding(14)
        .frame(width: 262)
        .background(MeloTheme.subHeaderBg)
        .preferredColorScheme(.dark)
    }

    private func modeTogglePill(icon: String, title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? Color(white: 0.92) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isActive ? Color.clear : Color.white.opacity(0.06), lineWidth: 1)
            )
            .foregroundStyle(isActive ? Color.black : MeloTheme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private func outputDeviceButton(title: String, deviceID: AudioDeviceID?, isSelected: Bool) -> some View {
        Button {
            withAnimation(MeloMotion.micro) {
                store.deviceManager.selectDevice(deviceID)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isSelected ? MeloTheme.accentBright : MeloTheme.textMuted)
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .white : MeloTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .padding(.vertical, 3.5)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func popoverActionRow(icon: String, title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        PopoverHoverRow(icon: icon, title: title, disabled: disabled, action: action)
    }
}

private struct PopoverHoverRow: View {
    let icon: String
    let title: String
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(disabled ? MeloTheme.textMuted : (isHovered ? MeloTheme.textPrimary : MeloTheme.textSecondary))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(disabled ? MeloTheme.textMuted : (isHovered ? .white : MeloTheme.textPrimary))
                Spacer()
            }
            .padding(.vertical, 5.5)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered && !disabled ? Color.white.opacity(0.07) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { h in withAnimation(MeloMotion.micro) { isHovered = h } }
    }
}
