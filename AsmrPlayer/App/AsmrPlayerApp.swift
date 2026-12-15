import SwiftUI

@main
struct AsmrPlayerApp: App {
    @StateObject private var player = AudioPlayerManager()
    @StateObject private var library = LibraryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(player)
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .tint(Color(red: 0.62, green: 0.55, blue: 0.95))
        }
    }
}
