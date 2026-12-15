import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("收藏或历史", selection: $tab) {
                    Text("收藏").tag(0)
                    Text("历史").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()

                if tab == 0 {
                    if library.favorites.isEmpty {
                        EmptyStateView(systemImage: "heart",
                                       title: "还没有收藏",
                                       message: "在列表或播放页点爱心就能收藏")
                    } else {
                        TrackListView(tracks: library.favorites)
                    }
                } else {
                    if library.history.isEmpty {
                        EmptyStateView(systemImage: "clock.arrow.circlepath",
                                       title: "还没有播放历史",
                                       message: "播过的音频会出现在这里")
                    } else {
                        TrackListView(tracks: library.history)
                    }
                }
            }
            .navigationTitle("我的")
            .background(LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.14), .black],
                                       startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
            .toolbar {
                if tab == 1, !library.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空历史", role: .destructive) {
                            library.clearHistory()
                        }
                    }
                }
            }
        }
    }
}
