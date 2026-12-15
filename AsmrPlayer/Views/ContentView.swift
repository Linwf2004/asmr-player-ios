import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPlayer = false
    @State private var wasBackgrounded = false

    var body: some View {
        Group {
            if #available(iOS 26.1, *) {
                // Liquid Glass: floating glass tab bar (automatic with the
                // iOS 26 SDK) plus the mini player as a glass bottom
                // accessory above it, Apple Music style. isEnabled hides
                // the accessory pill entirely when nothing is playing.
                tabView
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory(isEnabled: player.currentTrack != nil) {
                        MiniPlayerView(inBottomAccessory: true) { showPlayer = true }
                    }
            } else if #available(iOS 26.0, *) {
                tabView
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory {
                        MiniPlayerView(inBottomAccessory: true) { showPlayer = true }
                    }
            } else {
                // Pre-Liquid-Glass fallback: mini player pinned above the
                // tab bar with a material background.
                tabView
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        MiniPlayerView { showPlayer = true }
                    }
            }
        }
        .background(AppBackground())
        .onAppear { player.startLiveActivityIfNeeded() }
        .onChange(of: scenePhase) { _, phase in
            // Tapping the Dynamic Island / lock-screen Now Playing just
            // foregrounds the app; land on the player page like Apple Music.
            if phase == .background {
                wasBackgrounded = true
            } else if phase == .active, wasBackgrounded {
                wasBackgrounded = false
                if player.currentTrack != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showPlayer = true
                    }
                }
            }
        }
        .onOpenURL { url in
            if url.scheme == "jingtingasmr", player.currentTrack != nil {
                showPlayer = true
            }
        }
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

    private var tabView: some View {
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
    }
}
