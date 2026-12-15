import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @State private var showPlayer = false

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                HomeView()
                    .tabItem { Label("首页", systemImage: "moon.zzz.fill") }
                SearchView()
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                LibraryView()
                    .tabItem { Label("我的", systemImage: "heart.fill") }
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape.fill") }
            }

            MiniPlayerView {
                showPlayer = true
            }
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $showPlayer) {
            PlayerView()
        }
        .alert("播放出错", isPresented: Binding(
            get: { player.errorMessage != nil && !showPlayer },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { player.errorMessage = nil }
        } message: {
            Text(player.errorMessage ?? "")
        }
    }
}
