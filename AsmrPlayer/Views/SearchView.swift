import SwiftUI

struct SearchView: View {
    @State private var keyword = ""
    @State private var submittedKeyword = ""
    @State private var tracks: [Track] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var hasSearched = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("搜索中…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    EmptyStateView(systemImage: "wifi.exclamationmark",
                                   title: "搜索失败",
                                   message: errorMessage)
                } else if !hasSearched {
                    EmptyStateView(systemImage: "magnifyingglass",
                                   title: "搜 B站 ASMR",
                                   message: "输入关键词，比如 UP主名、耳语、雨声")
                } else if tracks.isEmpty {
                    EmptyStateView(systemImage: "moon.zzz",
                                   title: "没有结果",
                                   message: "换个关键词试试")
                } else {
                    TrackListView(tracks: tracks,
                                  isLoadingMore: isLoadingMore,
                                  hasMore: hasMore) {
                        Task { await loadMore() }
                    }
                }
            }
            .navigationTitle("搜索")
            .background(LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.14), .black],
                                       startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
            .searchable(text: $keyword, prompt: "ASMR 关键词 / UP主")
            .onSubmit(of: .search) {
                Task { await search() }
            }
        }
    }

    private func search() async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        submittedKeyword = query
        hasSearched = true
        isLoading = true
        errorMessage = nil
        do {
            let result = try await BilibiliService.shared.search(keyword: query, page: 1)
            tracks = result.tracks
            page = 1
            hasMore = result.hasMore
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            tracks = []
        }
        isLoading = false
    }

    private func loadMore() async {
        guard hasMore, !isLoadingMore, !submittedKeyword.isEmpty else { return }
        isLoadingMore = true
        do {
            let result = try await BilibiliService.shared.search(keyword: submittedKeyword, page: page + 1)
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
