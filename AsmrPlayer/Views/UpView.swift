import SwiftUI

/// ASMR 博主（UP主）主页：资料、本地关注、投稿列表（最新/最热、分页、全部播放）。
struct UpView: View {
    let mid: Int64
    var initialName: String = ""

    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore

    @State private var profile: UpProfile?
    @State private var tracks: [Track] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var order: UpVideoOrder = .pubdate
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("排序", selection: $order) {
                ForEach(UpVideoOrder.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            if isLoading, tracks.isEmpty {
                Spacer()
                ProgressView()
                Spacer()
            } else if let errorMessage, tracks.isEmpty {
                EmptyStateView(systemImage: "exclamationmark.triangle",
                               title: "加载失败",
                               message: errorMessage)
            } else if tracks.isEmpty {
                EmptyStateView(systemImage: "moon.zzz",
                               title: "还没有投稿",
                               message: "这位博主暂时没有公开视频")
            } else {
                TrackListView(tracks: tracks,
                              isLoadingMore: isLoadingMore,
                              hasMore: hasMore,
                              onRefresh: { await reloadVideos() }) {
                    Task { await loadMore() }
                }
            }
        }
        .background(AppBackground())
        .navigationTitle(profile?.name ?? initialName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAll() }
        .onChange(of: order) { _, _ in
            Task { await reloadVideos() }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                AsyncImage(url: profile?.face) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        ZStack {
                            Color.primary.opacity(0.08)
                            Image(systemName: "person.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(profile?.name ?? initialName)
                        .font(.headline)
                        .lineLimit(1)
                    if let profile {
                        Text("\(Self.countText(profile.follower))粉丝 · \(Self.countText(profile.following))关注")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let sign = profile?.sign, !sign.isEmpty {
                        Text(sign)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                Button {
                    guard let profile else { return }
                    library.toggleFollow(profile)
                } label: {
                    Label(library.isFollowing(mid) ? "已关注" : "关注",
                          systemImage: library.isFollowing(mid) ? "checkmark" : "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(profile == nil)

                Button {
                    guard let first = tracks.first else { return }
                    library.addHistory(first)
                    player.play(track: first, in: tracks)
                } label: {
                    Label("全部播放", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(tracks.isEmpty)
            }
        }
        .padding()
    }

    private static func countText(_ value: Int) -> String {
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000)
        }
        return "\(value)"
    }

    private func loadAll() async {
        guard profile == nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let profileTask = BilibiliService.shared.upProfile(mid: mid)
            async let videosTask = BilibiliService.shared.upVideos(mid: mid, page: 1, order: order, authorName: initialName)
            profile = try await profileTask
            let videos = try await videosTask
            tracks = videos.tracks
            page = 1
            hasMore = videos.hasMore
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reloadVideos() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let videos = try await BilibiliService.shared.upVideos(mid: mid, page: 1, order: order, authorName: initialName)
            guard !videos.tracks.isEmpty || tracks.isEmpty else { return }
            tracks = videos.tracks
            page = 1
            hasMore = videos.hasMore
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if tracks.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadMore() async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let videos = try await BilibiliService.shared.upVideos(mid: mid, page: page + 1, order: order)
            let known = Set(tracks.map(\.id))
            tracks.append(contentsOf: videos.tracks.filter { !known.contains($0.id) })
            page += 1
            hasMore = videos.hasMore
        } catch {
            hasMore = false
        }
    }
}
