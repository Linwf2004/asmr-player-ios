import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var tab = 0

    var body: some View {
        AppNavigationContainer {
            Group {
                if tab == 0 {
                    if library.favorites.isEmpty {
                        EmptyStateView(systemImage: "heart",
                                       title: "还没有收藏",
                                       message: "在列表或播放页点爱心就能收藏")
                    } else {
                        TrackListView(tracks: library.favorites)
                    }
                } else if tab == 2 {
                    if library.followedUps.isEmpty {
                        EmptyStateView(systemImage: "person.crop.circle.badge.plus",
                                       title: "还没有关注博主",
                                       message: "长按任意音频选「查看博主主页」，或在播放页点博主名字，进去就能关注")
                    } else {
                        List {
                            ForEach(library.followedUps) { up in
                                NavigationLink {
                                    UpView(mid: up.mid, initialName: up.name)
                                } label: {
                                    HStack(spacing: 12) {
                                        CachedCoverImage(url: up.face, maxPixel: 132, placeholderIcon: "person.fill")
                                        .frame(width: 44, height: 44)
                                        .clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(up.name).font(.subheadline)
                                            if let sign = up.sign, !sign.isEmpty {
                                                Text(sign)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                }
                                .listRowBackground(Color.clear)
                            }
                        }
                        .listStyle(.plain)
                        .hideScrollContentBackground()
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
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("收藏或历史", selection: $tab) {
                    Text("收藏").tag(0)
                    Text("历史").tag(1)
                    Text("关注博主").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) { Divider() }
            }
            .navigationTitle("我的")
            .background(AppBackground())
            .toolbar {
                // ToolbarContentBuilder buildIf is iOS 16+; keep the item
                // always present and hide it when not applicable (iOS 15).
                ToolbarItem(placement: .navigationBarTrailing) {
                    if tab == 1, !library.history.isEmpty {
                        Button("清空历史", role: .destructive) {
                            library.clearHistory()
                        }
                    } else {
                        EmptyView()
                    }
                }
            }
        }
    }
}
