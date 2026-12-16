import SwiftUI

/// iOS 15 fallbacks so the app runs on iOS 15-16 as well as 17+.
/// NavigationStack/navigationDestination/scrollContentBackground are
/// iOS 16+; on iOS 15 use a stack-style NavigationView and leave the
/// list background as-is (rows are already clear over AppBackground).
struct AppNavigationContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }
                .navigationViewStyle(.stack)
        }
    }
}

extension View {
    @ViewBuilder
    func hideScrollContentBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

/// Pushes the UP主 page: navigationDestination on iOS 16+, a hidden
/// NavigationLink driven by the same state on iOS 15.
struct UpNavigationDestination: ViewModifier {
    @Binding var upTarget: TrackListView.UpTarget?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.navigationDestination(item: $upTarget) { target in
                UpView(mid: target.mid, initialName: target.name)
            }
        } else {
            content.background(
                NavigationLink(
                    destination: Group {
                        if let target = upTarget {
                            UpView(mid: target.mid, initialName: target.name)
                        }
                    },
                    isActive: Binding(
                        get: { upTarget != nil },
                        set: { if !$0 { upTarget = nil } }
                    )
                ) { EmptyView() }
                .hidden()
            )
        }
    }
}
