import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPlayer = false
    @State private var wasBackgrounded = false
    @StateObject private var tabBarController = TabBarMinimizeController()

    var body: some View {
        Group {
            if #available(iOS 26.1, *) {
                // Liquid Glass: floating glass tab bar (automatic with the
                // iOS 26 SDK) plus the mini player as a glass bottom
                // accessory above it, Apple Music style. isEnabled hides
                // the accessory pill entirely when nothing is playing.
                tabView
                    .tabBarMinimizeBehavior(tabBarController.forceExpanded ? .never : .onScrollDown)
                    .tabViewBottomAccessory(isEnabled: player.currentTrack != nil) {
                        MiniPlayerView(inBottomAccessory: true) { showPlayer = true }
                    }
            } else if #available(iOS 26.0, *) {
                tabView
                    .tabBarMinimizeBehavior(tabBarController.forceExpanded ? .never : .onScrollDown)
                    .tabViewBottomAccessory {
                        MiniPlayerView(inBottomAccessory: true) { showPlayer = true }
                    }
            } else {
                // Pre-Liquid-Glass fallback. The inset must live on each
                // tab's content, not on the TabView itself: a bottom
                // safeAreaInset on TabView lands inside the tab bar area
                // and the mini player covers the tab bar. On tab content
                // the bottom safe area sits above the tab bar, so the
                // player floats above it and scroll content is inset
                // automatically.
                legacyTabView
            }
        }
        .environmentObject(tabBarController)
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

    /// Pre-iOS 26 tab view: same tabs, each with the mini player inset
    /// above the tab bar. MiniPlayerView carries its own 6pt bottom
    /// padding, which becomes the gap above the tab bar.
    private var legacyTabView: some View {
        TabView {
            HomeView()
                .modifier(LegacyMiniPlayerInset(showPlayer: $showPlayer))
                .tabItem { Label("首页", systemImage: "moon.zzz.fill") }
            SearchView()
                .modifier(LegacyMiniPlayerInset(showPlayer: $showPlayer))
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            LibraryView()
                .modifier(LegacyMiniPlayerInset(showPlayer: $showPlayer))
                .tabItem { Label("我的", systemImage: "heart.fill") }
            SettingsView()
                .modifier(LegacyMiniPlayerInset(showPlayer: $showPlayer))
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
    }
}

/// Bottom safe-area inset hosting the mini player inside a tab's content
/// (pre-iOS 26 only). Applied only while a track exists so no blank space
/// is reserved when nothing is playing; scroll views get their bottom
/// content inset from the safe area automatically.
private struct LegacyMiniPlayerInset: ViewModifier {
    @EnvironmentObject private var player: AudioPlayerManager
    @Binding var showPlayer: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if player.currentTrack != nil {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerView { showPlayer = true }
            }
        } else {
            content
        }
    }
}


/// The system .onScrollDown minimize behavior shrinks the tab bar but, in
/// this layout (List inside NavigationStack + bottom accessory), never
/// expands it again when the user scrolls back toward the top. So we track
/// scroll direction ourselves and flip the behavior: scrolling back
/// (finger down / offset shrinking) or near the top forces .never, which
/// expands the bar; scrolling deeper (finger up) restores .onScrollDown so
/// it can shrink again.
final class TabBarMinimizeController: ObservableObject {
    @Published private(set) var forceExpanded = true
    private var accumulatedDelta: CGFloat = 0

    func handleScroll(delta: CGFloat, offset: CGFloat) {
        if offset <= 20 {
            accumulatedDelta = 0
            setForceExpanded(true)
            return
        }
        accumulatedDelta += delta
        if accumulatedDelta < -10 {
            // Finger dragging down, back toward the top: expand.
            accumulatedDelta = 0
            setForceExpanded(true)
        } else if accumulatedDelta > 30 {
            // Finger pushing up, deeper into the list: allow shrink.
            accumulatedDelta = 0
            setForceExpanded(false)
        }
    }

    private func setForceExpanded(_ value: Bool) {
        if forceExpanded != value { forceExpanded = value }
    }
}

/// Reports list scroll direction to TabBarMinimizeController (iOS 18+;
/// earlier systems have no tab bar minimize behavior to manage).
struct TabBarScrollTracker: ViewModifier {
    @EnvironmentObject private var controller: TabBarMinimizeController
    @State private var lastOffset: CGFloat?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { _, newOffset in
                if let lastOffset {
                    controller.handleScroll(delta: newOffset - lastOffset, offset: newOffset)
                }
                lastOffset = newOffset
            }
        } else {
            content
        }
    }
}

extension View {
    func trackTabBarScroll() -> some View {
        modifier(TabBarScrollTracker())
    }
}
