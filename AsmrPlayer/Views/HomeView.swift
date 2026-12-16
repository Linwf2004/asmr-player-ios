import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var library: LibraryStore

    static let recommendKey = "__recommend__"
    private let categories: [(name: String, keyword: String)] = [
        ("为你推荐", HomeView.recommendKey),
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

    @State private var selected = HomeView.recommendKey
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
    // Recommendation paging state (type keyword behind the mixed list).
    @State private var recommendKeyword = "ASMR 助眠"
    @State private var recommendOrder = "click"

    var body: some View {
        AppNavigationContainer {
            content
                .safeAreaInset(edge: .top, spacing: 0) { categoryBar }
                .navigationTitle("静听 ASMR")
                // Inline title: the large title slides under the frosted
                // category bar inset and gets covered while scrolling.
                .navigationBarTitleDisplayMode(.inline)
                .background(AppBackground())
                .task {
                    AppLog.log("stage: home task, tracks=\(tracks.count)")
                    if tracks.isEmpty {
                        await loadSelected()
                        AppLog.log("stage: home loaded, tracks=\(tracks.count) error=\(errorMessage ?? "none")")
                    }
                }
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.keyword) { category in
                    Button(category.name) {
                        selected = category.keyword
                        Task { await loadSelected() }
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
        // Frosted blur so list rows scrolling underneath are blurred out.
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading, tracks.isEmpty {
            ProgressView("正在找助眠音频…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, tracks.isEmpty {
            VStack {
                EmptyStateView(systemImage: "wifi.exclamationmark",
                               title: "加载失败",
                               message: errorMessage)
                Button("重试") { Task { await loadSelected() } }
                    .buttonStyle(.borderedProminent)
                    .padding(.bottom, 24)
            }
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

    private func refresh() async {
        if selected == Self.recommendKey {
            await loadRecommend()
        } else {
            orderIndex += 1
            await load(keyword: selected)
        }
    }

    private func loadSelected() async {
        if selected == Self.recommendKey {
            await loadRecommend()
        } else {
            await load(keyword: selected)
        }
    }

    // MARK: - Personalized recommendations

    /// Every launch (and every pull-to-refresh on 为你推荐) builds a fresh
    /// batch: the type keyword rotates among the types the user actually
    /// listens to, the sort order and page rotate by a persisted launch
    /// counter, latest uploads from frequently-played / followed UP主 are
    /// mixed into the front, and already-heard tracks are filtered out.
    private func loadRecommend() async {
        isLoading = true
        defer { isLoading = false }

        let defaults = UserDefaults.standard
        let batch = defaults.integer(forKey: "recommendBatch") + 1
        defaults.set(batch, forKey: "recommendBatch")
        let lastIDs = Set(defaults.stringArray(forKey: "lastRecommendIDs") ?? [])

        let profile = tasteProfile()
        let keyword = profile.keywords.isEmpty
            ? categories.dropFirst().randomElement()!.keyword
            : profile.keywords[batch % profile.keywords.count]
        let order = refreshOrders[batch % refreshOrders.count]
        var page = 1 + (batch % 3)
        recommendKeyword = keyword
        recommendOrder = order

        do {
            var merged = try await fetchRecommendBatch(keyword: keyword, order: order,
                                                       page: page, authors: profile.authors,
                                                       familiar: profile.familiar)
            // Too similar to last time: shift one page and try once more.
            let overlap = merged.filter { lastIDs.contains($0.id) }.count
            if !merged.isEmpty, Double(overlap) / Double(merged.count) > 0.6 {
                page += 1
                if let retry = try? await fetchRecommendBatch(keyword: keyword, order: order,
                                                              page: page, authors: profile.authors,
                                                              familiar: profile.familiar),
                   !retry.isEmpty {
                    merged = retry
                }
            }
            guard !merged.isEmpty || tracks.isEmpty else { return }
            tracks = merged
            self.page = page
            hasMore = true
            errorMessage = nil
            defaults.set(Array(merged.prefix(40).map(\.id)), forKey: "lastRecommendIDs")
        } catch is CancellationError {
        } catch {
            // Fall back to a plain category search; never blank the home tab.
            if tracks.isEmpty {
                await load(keyword: keyword)
            }
        }
    }

    private func fetchRecommendBatch(keyword: String, order: String, page: Int,
                                     authors: [(mid: Int64, name: String)],
                                     familiar: Set<Int64>) async throws -> [Track] {
        async let searchTask = BilibiliService.shared.search(keyword: keyword, page: page, order: order)
        async let authorTask = fetchAuthorTracks(authors)
        // Drop 充电 (unplayable) and positively-unrelated items from both
        // sources; author uploads are where non-ASMR posts sneak in.
        var searched = RelevanceFilter.filterForDiscovery(try await searchTask.tracks,
                                                          familiarAuthors: familiar)
        let fromAuthors = RelevanceFilter.filterForDiscovery(await authorTask,
                                                             familiarAuthors: familiar)
        // Filtering thinned the batch: pull one more search page to top up.
        if searched.count + fromAuthors.count < 10,
           let extra = try? await BilibiliService.shared.search(keyword: keyword, page: page + 1, order: order) {
            let known = Set(searched.map(\.id))
            searched.append(contentsOf: RelevanceFilter
                .filterForDiscovery(extra.tracks, familiarAuthors: familiar)
                .filter { !known.contains($0.id) })
        }

        let heard = Set(library.history.map(\.id))
        var seen = Set<String>()
        var fresh: [Track] = []
        var heardFallback: [Track] = []
        // Interleave author uploads with type results at the front so the
        // list starts from familiar UP主 but is not only them.
        var authorQueue = fromAuthors
        var searchQueue = searched
        var interleaved: [Track] = []
        while !authorQueue.isEmpty || !searchQueue.isEmpty {
            if !authorQueue.isEmpty { interleaved.append(authorQueue.removeFirst()) }
            if !searchQueue.isEmpty { interleaved.append(searchQueue.removeFirst()) }
            if !searchQueue.isEmpty { interleaved.append(searchQueue.removeFirst()) }
        }
        for track in interleaved where seen.insert(track.id).inserted {
            if heard.contains(track.id) {
                heardFallback.append(track)
            } else {
                fresh.append(track)
            }
        }
        // Keep some already-heard items at the tail only if fresh is thin.
        if fresh.count < 8 {
            fresh.append(contentsOf: heardFallback.prefix(8 - fresh.count))
        }
        return fresh
    }

    private func fetchAuthorTracks(_ authors: [(mid: Int64, name: String)]) async -> [Track] {
        var result: [Track] = []
        for author in authors.prefix(2) {
            if let page = try? await BilibiliService.shared.upVideos(
                mid: author.mid, page: 1, order: .pubdate, authorName: author.name) {
                result.append(contentsOf: page.tracks.prefix(6))
            }
        }
        return result
    }

    /// Frequent UP主 and type keywords from history (weight 1) and
    /// favorites (weight 3); followed UP主 always count as frequent.
    private func tasteProfile() -> (keywords: [String], authors: [(mid: Int64, name: String)],
                                    familiar: Set<Int64>) {
        var authorScore: [Int64: (name: String, score: Int)] = [:]
        var typeScore: [String: Int] = [:]
        let typeHints: [(hint: String, keyword: String)] = [
            ("耳语", "ASMR 耳语"), ("采耳", "ASMR 采耳"), ("敲击", "ASMR 敲击"),
            ("口腔", "ASMR 口腔音"), ("角色扮演", "ASMR 角色扮演"), ("按摩", "ASMR 按摩"),
            ("翻书", "ASMR 翻书"), ("心跳", "ASMR 心跳"), ("雨声", "雨声 白噪音 睡眠"),
            ("白噪音", "雨声 白噪音 睡眠"), ("whisper", "ASMR whisper"),
            ("rain", "rain sounds sleep"), ("助眠", "ASMR 助眠"), ("sleep", "ASMR sleep")
        ]
        func absorb(_ track: Track, weight: Int) {
            if let mid = track.authorMid {
                let old = authorScore[mid]?.score ?? 0
                authorScore[mid] = (track.author, old + weight)
            }
            let title = track.title.lowercased()
            for hint in typeHints where title.contains(hint.hint) {
                typeScore[hint.keyword, default: 0] += weight
            }
        }
        for track in library.history { absorb(track, weight: 1) }
        for track in library.favorites { absorb(track, weight: 3) }
        for up in library.followedUps {
            let old = authorScore[up.mid]?.score ?? 0
            authorScore[up.mid] = (up.name, old + 5)
        }
        let keywords = typeScore.sorted { $0.value > $1.value }.prefix(3).map(\.key)
        let authors = authorScore.sorted { $0.value.score > $1.value.score }
            .prefix(2).map { (mid: $0.key, name: $0.value.name) }
        return (Array(keywords), Array(authors), Set(authorScore.keys))
    }

    private func load(keyword: String) async {
        isLoading = true
        defer { isLoading = false }
        // Every open / category switch / refresh rotates sort order and
        // start page by a persisted per-category batch counter, like
        // 为你推荐, so category pages are not the same fixed batch.
        let defaults = UserDefaults.standard
        let batchKey = "categoryBatch-\(keyword)"
        let batch = defaults.integer(forKey: batchKey) + 1
        defaults.set(batch, forKey: batchKey)
        orderIndex = batch
        var startPage = 1 + (batch % 3)
        let lastIDs = Set(defaults.stringArray(forKey: "lastCategoryIDs-\(keyword)") ?? [])
        do {
            let familiar = tasteProfile().familiar
            var result = try await BilibiliService.shared.search(keyword: keyword, page: startPage, order: currentOrder)
            var filtered = RelevanceFilter.filterForDiscovery(result.tracks, familiarAuthors: familiar)
            var loadedPage = startPage
            // Too similar to the last batch shown for this category: shift a page.
            let overlap = filtered.filter { lastIDs.contains($0.id) }.count
            if !filtered.isEmpty, Double(overlap) / Double(filtered.count) > 0.6,
               let shifted = try? await BilibiliService.shared.search(keyword: keyword, page: startPage + 1, order: currentOrder) {
                let shiftedFiltered = RelevanceFilter.filterForDiscovery(shifted.tracks, familiarAuthors: familiar)
                if !shiftedFiltered.isEmpty {
                    result = shifted
                    filtered = shiftedFiltered
                    loadedPage = startPage + 1
                    startPage += 1
                }
            }
            // Filtering （充电/无关） thinned the page: top up from the next page.
            if filtered.count < 8, result.hasMore,
               let extra = try? await BilibiliService.shared.search(keyword: keyword, page: loadedPage + 1, order: currentOrder) {
                let known = Set(filtered.map(\.id))
                filtered.append(contentsOf: RelevanceFilter
                    .filterForDiscovery(extra.tracks, familiarAuthors: familiar)
                    .filter { !known.contains($0.id) })
                result = extra
                loadedPage += 1
            }
            defaults.set(Array(filtered.prefix(40).map(\.id)), forKey: "lastCategoryIDs-\(keyword)")
            // A failed/empty refresh must not wipe the list already shown.
            guard !filtered.isEmpty || tracks.isEmpty else { return }
            tracks = filtered
            page = loadedPage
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
            let isRecommend = selected == Self.recommendKey
            let familiar = tasteProfile().familiar
            // Keep paging (up to 3 pages) until filtering leaves something
            // to append, so a fully-filtered page doesn't stall the list.
            var appended = 0
            var attempts = 0
            while appended == 0, attempts < 3, hasMore {
                attempts += 1
                let result = try await BilibiliService.shared.search(
                    keyword: isRecommend ? recommendKeyword : selected,
                    page: page + 1,
                    order: isRecommend ? recommendOrder : currentOrder)
                let existing = Set(tracks.map { $0.id })
                let fresh = RelevanceFilter
                    .filterForDiscovery(result.tracks, familiarAuthors: familiar)
                    .filter { !existing.contains($0.id) }
                tracks.append(contentsOf: fresh)
                appended = fresh.count
                page += 1
                hasMore = result.hasMore
            }
        } catch {
            hasMore = false
        }
        isLoadingMore = false
    }
}
