import SwiftUI

struct TrackRowView: View, Equatable {
    let track: Track
    var isCurrent: Bool = false
    var isFavorite: Bool = false
    var onToggleFavorite: () -> Void = {}

    static func == (lhs: TrackRowView, rhs: TrackRowView) -> Bool {
        lhs.track == rhs.track && lhs.isCurrent == rhs.isCurrent
            && lhs.isFavorite == rhs.isFavorite
    }

    var body: some View {
        HStack(spacing: 12) {
            CachedCoverImage(url: track.cover, maxPixel: 288)
            .frame(width: 96, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.subheadline)
                    .lineLimit(2)
                    .foregroundStyle(isCurrent ? Color(red: 0.62, green: 0.55, blue: 0.95) : .primary)
                HStack(spacing: 8) {
                    if track.isPaid {
                        Text("充电·试听")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                    Text(track.author)
                    Text(track.durationText)
                    if let playCountText = track.playCountText {
                        Text(playCountText)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(isFavorite ? .pink : .secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct TrackListView: View {
    let tracks: [Track]
    var isLoadingMore: Bool = false
    var hasMore: Bool = false
    var onRefresh: (() async -> Void)?
    var onLoadMore: (() -> Void)?

    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore
    @State private var upTarget: UpTarget?
    @State private var lastOffsetY: CGFloat = 0
    @State private var accumulatedDelta: CGFloat = 0

    struct UpTarget: Identifiable, Hashable {
        var mid: Int64
        var name: String
        var id: Int64 { mid }
    }

    var body: some View {
        Group {
            if let onRefresh {
                // refreshable must sit on the scroll view itself; on an
                // outer container pull-to-refresh never triggers.
                list.refreshable { await onRefresh() }
            } else {
                list
            }
        }
        .navigationDestination(item: $upTarget) { target in
            UpView(mid: target.mid, initialName: target.name)
        }
    }

    private var list: some View {
        List {
            ForEach(tracks) { track in
                TrackRowView(track: track,
                             isCurrent: player.currentTrack?.id == track.id,
                             isFavorite: library.isFavorite(track)) {
                    library.toggleFavorite(track)
                }
                .equatable()
                    .listRowBackground(Color.clear)
                    .onTapGesture {
                        // 充电 videos play their official preview segment.
                        library.addHistory(track)
                        player.play(track: track, in: tracks)
                    }
                    .contextMenu {
                        if let mid = track.authorMid {
                            Button {
                                upTarget = UpTarget(mid: mid, name: track.author)
                            } label: {
                                Label("查看博主主页", systemImage: "person.crop.circle")
                            }
                        }
                        Button {
                            library.toggleFavorite(track)
                        } label: {
                            Label(library.isFavorite(track) ? "取消收藏" : "收藏",
                                  systemImage: library.isFavorite(track) ? "heart.slash" : "heart")
                        }
                    }
                    .onAppear {
                        if track.id == tracks.last?.id, hasMore, !isLoadingMore {
                            onLoadMore?()
                        }
                    }
            }
            if isLoadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .modifier(ScrollDirectionReporter(lastOffsetY: $lastOffsetY,
                                          accumulatedDelta: $accumulatedDelta))
    }
}

extension Notification.Name {
    /// Posted when the user scrolls back toward the top (expand the tab
    /// bar) or deeper into the list (allow it to shrink again).
    static let tabBarExpand = Notification.Name("tabBarExpand")
    static let tabBarShrink = Notification.Name("tabBarShrink")
}

/// The system minimize-on-scroll does not reliably re-expand when the
/// user scrolls back down toward the top, so report direction changes
/// (with hysteresis) and let ContentView toggle the behavior.
private struct ScrollDirectionReporter: ViewModifier {
    @Binding var lastOffsetY: CGFloat
    @Binding var accumulatedDelta: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { _, newY in
                let delta = newY - lastOffsetY
                lastOffsetY = newY
                if delta == 0 { return }
                // Reset accumulation when direction flips.
                if (delta > 0) != (accumulatedDelta > 0) { accumulatedDelta = 0 }
                accumulatedDelta += delta
                // Only report scroll-back expansion. Reporting shrink too
                // made the bar oscillate between shrunk and expanded
                // mid-scroll; the system shrinks it on its own once
                // ContentView re-arms minimize after a pause.
                if accumulatedDelta < -60 {
                    accumulatedDelta = 0
                    NotificationCenter.default.post(name: .tabBarExpand, object: nil)
                }
            }
        } else {
            content
        }
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
