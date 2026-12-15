import SwiftUI

struct HomeView: View {
    private let categories: [(name: String, keyword: String)] = [
        ("助眠", "ASMR 助眠"),
        ("耳语", "ASMR 耳语"),
        ("雨声白噪音", "雨声 白噪音 睡眠"),
        ("敲击", "ASMR 敲击"),
        ("口腔音", "ASMR 口腔音"),
        ("角色扮演", "ASMR 角色扮演"),
        ("采耳", "ASMR 采耳"),
        ("按摩", "ASMR 按摩"),
        ("翻书", "ASMR 翻书"),
        ("心跳", "ASMR 心跳"),
        ("Sleep", "ASMR sleep"),
        ("Whisper", "ASMR whisper"),
        ("Rain", "rain sounds sleep")
    ]

    @State private var selected = "ASMR 助眠"
    @State private var tracks: [Track] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    // Pull-to-refresh rotates the Bilibili sort order so each refresh
    // visibly returns a different batch instead of the same page 1.
    private let refreshOrders = ["click", "pubdate", "totalrank", "dm", "stow"]
    @State private var orderIndex = 0
    private var currentOrder: String { refreshOrders[orderIndex % refreshOrders.count] }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.keyword) { category in
                            Button(category.name) {
                                selected = category.keyword
                                orderIndex = 0
                                Task { await load(keyword: category.keyword) }
                            }
                            .buttonStyle(.bordered)
                            .tint(selected == category.keyword
                                  ? Color(red: 0.62, green: 0.55, blue: 0.95)
                                  : Color.primary.opacity(0.12))
                            .foregroundStyle(selected == category.keyword ? .white : .primary)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }

                if isLoading, tracks.isEmpty {
                    Spacer()
                    ProgressView("正在找助眠音频…")
                    Spacer()
                } else if let errorMessage, tracks.isEmpty {
                    EmptyStateView(systemImage: "wifi.exclamationmark",
                                   title: "加载失败",
                                   message: errorMessage)
                    Button("重试") { Task { await load(keyword: selected) } }
                        .buttonStyle(.borderedProminent)
                        .padding(.bottom, 24)
                } else if tracks.isEmpty {
                    EmptyStateView(systemImage: "moon.zzz",
                                   title: "没有结果",
                                   message: "换个分类试试")
                } else {
                    TrackListView(tracks: tracks,
                                  isLoadingMore: isLoadingMore,
                                  hasMore: hasMore,
                                  onRefresh: { await refresh() }) {
                        Task { await loadMore() }
                    }
                }
            }
            .navigationTitle("静听 ASMR")
            .background(AppBackground())
            .task {
                if tracks.isEmpty {
                    await load(keyword: selected)
                }
            }
        }
    }

    private func refresh() async {
        orderIndex += 1
        await load(keyword: selected)
    }

    private func load(keyword: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await BilibiliService.shared.search(keyword: keyword, page: 1, order: currentOrder)
            // A failed/empty refresh must not wipe the list already shown.
            guard !result.tracks.isEmpty || tracks.isEmpty else { return }
            tracks = result.tracks
            page = 1
            hasMore = result.hasMore
            errorMessage = nil
        } catch is CancellationError {
            // Pull-to-refresh / view updates cancel in-flight loads; not an error.
        } catch {
            if tracks.isEmpty {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func loadMore() async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        do {
            let result = try await BilibiliService.shared.search(keyword: selected, page: page + 1, order: currentOrder)
            let existing = Set(tracks.map { $0.id })
            tracks.append(contentsOf: result.tracks.filter { !existing.contains($0.id) })
            page += 1
            hasMore = result.hasMore
        } catch {
            hasMore = false
        }
        isLoadingMore = false
    }
}
