import SwiftUI

struct MiniPlayerView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    /// True when hosted in the iOS 26 tab view bottom accessory, which
    /// already provides the Liquid Glass pill background.
    var inBottomAccessory: Bool = false
    let onTap: () -> Void

    var body: some View {
        if let track = player.currentTrack {
            HStack(spacing: 12) {
                AsyncImage(url: track.cover) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color.primary.opacity(0.08)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline)
                        .lineLimit(1)
                    Text(player.currentPage.map { "\($0.part) · \(track.author)" } ?? track.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if player.isLoading {
                    ProgressView()
                } else {
                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                    }
                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(MiniPlayerBackground(inBottomAccessory: inBottomAccessory))
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
        }
    }
}

/// Liquid Glass pill for the standalone mini player; inside the tab view
/// bottom accessory the system already draws the glass, so no background
/// is added there. Falls back to ultra-thin material before iOS 26.
private struct MiniPlayerBackground: ViewModifier {
    let inBottomAccessory: Bool

    func body(content: Content) -> some View {
        if inBottomAccessory {
            content
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        } else {
            content
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        }
    }
}
