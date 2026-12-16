import Foundation
@_weakLinked import ActivityKit
@_weakLinked import AppIntents

/// Shared between the app and the widget extension: our own Live Activity
/// replaces the system Now Playing Dynamic Island presentation.
@available(iOS 16.1, *)
struct NowPlayingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var author: String
        var isPlaying: Bool
        var elapsed: Double
        var duration: Double
        var updatedAt: Date
        var isFavorite: Bool
        var coverData: Data?
    }
}

extension Notification.Name {
    static let asmrTogglePlayback = Notification.Name("asmr.togglePlayback")
    static let asmrNextTrack = Notification.Name("asmr.nextTrack")
    static let asmrPreviousTrack = Notification.Name("asmr.previousTrack")
    static let asmrToggleFavorite = Notification.Name("asmr.toggleFavorite")
}

/// Interactive Live Activity buttons run this intent in the app process.
@available(iOS 17.0, *)
struct TogglePlaybackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "播放/暂停"

    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .asmrTogglePlayback, object: nil)
        return .result()
    }
}

@available(iOS 17.0, *)
struct NextTrackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "下一首"

    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .asmrNextTrack, object: nil)
        return .result()
    }
}

@available(iOS 17.0, *)
struct PreviousTrackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "上一首"

    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .asmrPreviousTrack, object: nil)
        return .result()
    }
}

@available(iOS 17.0, *)
struct ToggleFavoriteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "收藏"

    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .asmrToggleFavorite, object: nil)
        return .result()
    }
}
