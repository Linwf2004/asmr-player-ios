import SwiftUI

@main
struct AsmrPlayerApp: App {
    init() {
        // Earliest point we control: start the in-app log before any
        // other initialization so launch crashes leave a trace.
        AppLog.start()
        AppLog.log("stage: app init")
    }

    @StateObject private var player = AudioPlayerManager()
    @StateObject private var library = LibraryStore()
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    player.isFavoriteProvider = { [weak library] track in
                        library?.isFavorite(track) ?? false
                    }
                    player.onToggleFavorite = { [weak library] track in
                        library?.toggleFavorite(track)
                    }
                }
                .environmentObject(player)
                .environmentObject(player.progress)
                .environmentObject(library)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .tint(Color(red: 0.62, green: 0.55, blue: 0.95))
        }
    }
}

/// Adaptive page background: deep indigo in dark mode, soft lavender in light.
struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.07, green: 0.07, blue: 0.14), .black]
                : [Color(red: 0.93, green: 0.92, blue: 0.98), Color(red: 0.98, green: 0.97, blue: 1.0)],
            startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
    }
}
