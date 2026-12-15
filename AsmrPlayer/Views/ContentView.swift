import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPlayer = false
    @State private var wasBackgrounded = false
    @StateObject private var tabBarController = TabBarMinimizeController()
    @State private var selectedTab = 0

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                // Custom glass tab bar + mini player stack. The system
                // tabViewBottomAccessory merged/overlapped with the
                // minimizing system tab bar and never expanded reliably
                // on scroll-back, so we hide the system bar and drive
                // shrink/expand ourselves from scroll direction. The
                // stack lives in a bottom safe-area inset, so list
                // content is inset automatically and the last row is
                // never covered.
                glassTabView
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: 0) {
                            if player.currentTrack != nil {
                                MiniPlayerView { showPlayer = true }
                            }
                            GlassTabBar(selectedTab: $selectedTab,
                                        isMinimized: tabBarController.isMinimized) {
                                tabBarController.expand()
                            }
                        }
                        .animation(.spring(response: 0.35, dampingFraction: 0.85),
                                   value: tabBarController.isMinimized)
                        .animation(.spring(response: 0.35, dampingFraction: 0.85),
                                   value: player.currentTrack != nil)
                    }
                    .onChange(of: selectedTab) { _, _ in
                        tabBarController.expand()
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

    private var glassTabView: some View {
        TabView(selection: $selectedTab) {
            HomeView()
                .tag(0)
                .toolbar(.hidden, for: .tabBar)
            SearchView()
                .tag(1)
                .toolbar(.hidden, for: .tabBar)
            LibraryView()
                .tag(2)
                .toolbar(.hidden, for: .tabBar)
            SettingsView()
                .tag(3)
                .toolbar(.hidden, for: .tabBar)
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


/// Drives the custom glass tab bar's shrink/expand from list scroll
/// direction: finger up deep into the list shrinks it to a small pill,
/// finger down back toward the top (or near the top) expands it again,
/// during the drag rather than after scrolling stops.
final class TabBarMinimizeController: ObservableObject {
    @Published private(set) var isMinimized = false
    private var accumulatedDelta: CGFloat = 0

    func expand() {
        accumulatedDelta = 0
        if isMinimized { isMinimized = false }
    }

    func handleScroll(delta: CGFloat, offset: CGFloat) {
        if offset <= 20 {
            expand()
            return
        }
        accumulatedDelta += delta
        if accumulatedDelta < -10 {
            // Finger dragging down, back toward the top: expand.
            accumulatedDelta = 0
            if isMinimized { isMinimized = false }
        } else if accumulatedDelta > 30 {
            // Finger pushing up, deeper into the list: shrink.
            accumulatedDelta = 0
            if !isMinimized { isMinimized = true }
        }
    }
}

/// Reports list scroll direction to TabBarMinimizeController (iOS 18+).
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

/// Self-drawn Liquid Glass tab bar (iOS 26). Expanded it is a full-width
/// glass capsule with four tabs; minimized it shrinks to a small pill
/// showing the current tab, tap to expand. The mini player sits above it
/// in the same stack, so the two can never overlap.
private struct GlassTabBar: View {
    @Binding var selectedTab: Int
    let isMinimized: Bool
    let onExpand: () -> Void

    private let tabs: [(title: String, icon: String)] = [
        ("首页", "moon.zzz.fill"),
        ("搜索", "magnifyingglass"),
        ("我的", "heart.fill"),
        ("设置", "gearshape.fill")
    ]

    var body: some View {
        Group {
            if isMinimized {
                HStack {
                    Button(action: onExpand) {
                        Image(systemName: tabs[selectedTab].icon)
                            .font(.title3)
                            .foregroundStyle(Color(red: 0.62, green: 0.55, blue: 0.95))
                            .frame(width: 56, height: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modifier(GlassCapsuleBackground())
                    Spacer()
                }
                .padding(.horizontal, 16)
            } else {
                HStack(spacing: 0) {
                    ForEach(tabs.indices, id: \.self) { index in
                        Button {
                            selectedTab = index
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: tabs[index].icon)
                                    .font(.system(size: 20))
                                Text(tabs[index].title)
                                    .font(.caption2)
                            }
                            .foregroundStyle(selectedTab == index
                                             ? Color(red: 0.62, green: 0.55, blue: 0.95)
                                             : Color.primary.opacity(0.65))
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .modifier(GlassCapsuleBackground())
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 4)
    }
}

private struct GlassCapsuleBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .background(.regularMaterial, in: Capsule())
        }
    }
}
