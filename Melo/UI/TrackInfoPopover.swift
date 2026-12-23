import SwiftUI
import AppKit

/// Album art, tags and audio format of the current track.
struct TrackInfoPopover: View {
    @Environment(PlayerStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let artwork = store.currentArtwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 224, height: 224)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )
                    .accessibilityLabel("Album artwork")
            }

            if store.currentTrack == nil {
                Text("No track loaded")
                    .font(.system(size: 12))
                    .foregroundStyle(MeloTheme.textSecondary)
            }

            if let track = store.currentTrack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(MeloTheme.textSecondary)
                            .lineLimit(1)
                    }

                    if !track.album.isEmpty {
                        Text(track.album)
                            .font(.system(size: 11.5))
                            .foregroundStyle(MeloTheme.textMuted)
                            .lineLimit(1)
                    }
                }

                Divider().overlay(MeloTheme.hairlineLight)

                VStack(spacing: 5) {
                    inspectorRow("Format", value: track.codecName + (track.isLossless ? " (Lossless)" : ""))
                    if track.bitrateKbps > 0 {
                        inspectorRow("Bitrate", value: "\(track.bitrateKbps) kbps")
                    }
                    if track.bitDepth > 0 {
                        inspectorRow("Bit Depth", value: "\(track.bitDepth)-bit")
                    }
                    if track.sampleRateHz > 0 {
                        inspectorRow("Sample Rate", value: Track.formatSampleRate(track.sampleRateHz))
                    }
                    inspectorRow("Channels", value: track.channelDescription)
                }

                Button {
                    dismiss()
                    NSWorkspace.shared.activateFileViewerSelecting([track.url])
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                        Text("Reveal in Finder")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))
                    .foregroundStyle(MeloTheme.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 252)
        .background(MeloTheme.subHeaderBg)
        .preferredColorScheme(.dark)
    }

    private func inspectorRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(MeloTheme.textMuted)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(MeloTheme.textPrimary)
        }
    }
}
