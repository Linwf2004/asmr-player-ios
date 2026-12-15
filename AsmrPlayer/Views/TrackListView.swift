import SwiftUI

struct TrackRowView: View {
    let track: Track
    var isCurrent: Bool = false

    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.cover) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    ZStack {
                        Color.primary.opacity(0.08)
                        Image(systemName: "moon.zzz.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 96, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.subheadline)
                    .lineLimit(2)
                    .foregroundStyle(isCurrent ? Color(red: 0.62, green: 0.55, blue: 0.95) : .primary)
                HStack(spacing: 8) {
                    if track.isPaid {
                        Text("充电")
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

            Button {
                library.toggleFavorite(track)
            } label: {
                Image(systemName: library.isFavorite(track) ? "heart.fill" : "heart")
                    .foregroundStyle(library.isFavorite(track) ? .pink : .secondary)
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
                TrackRowView(track: track, isCurrent: player.currentTrack?.id == track.id)
                    .listRowBackground(Color.clear)
                    .onTapGesture {
                        if track.isPaid {
                            player.errorMessage = "充电专属视频，无法播放"
                        } else {
                            library.addHistory(track)
                            player.play(track: track, in: tracks)
                        }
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
