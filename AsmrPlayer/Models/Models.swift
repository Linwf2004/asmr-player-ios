import Foundation

enum TrackSource: String, Codable, CaseIterable, Identifiable {
    case bilibili
    var id: String { rawValue }
    var displayName: String { "B站" }
}

struct Track: Identifiable, Codable, Hashable {
    var id: String
    var source: TrackSource
    var title: String
    var author: String
    var coverURL: String?
    var duration: Int?          // seconds
    var playCount: Int?
    var bvid: String?           // bilibili
    var authorMid: Int64?       // bilibili UP主 mid
    var publishedAt: Date?
    // Relevance / paid signals from the list APIs (optional so tracks
    // persisted by older builds still decode).
    var category: String?       // bilibili typename, e.g. 生活经验
    var tags: String?           // comma-separated video tags
    var summary: String?        // video description
    var isCharge: Bool?         // 充电专属 / 付费视频，未充电无法播放

    var isPaid: Bool { isCharge == true }

    var cover: URL? {
        Self.httpsURL(coverURL)
    }

    /// Bilibili sometimes returns protocol-relative ("//i0.hdslb.com/…")
    /// or plain-http image URLs; ATS blocks http and URL(string:) leaves
    /// "//…" hostless, so normalize both to https. Also covers tracks
    /// persisted by older builds.
    static func httpsURL(_ raw: String?) -> URL? {
        guard var raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { raw = "https:" + raw }
        if raw.hasPrefix("http://") { raw = "https://" + raw.dropFirst(7) }
        return URL(string: raw)
    }

    var durationText: String {
        guard let duration, duration > 0 else { return "--:--" }
        return Self.formatDuration(duration)
    }

    var playCountText: String? {
        guard let playCount else { return nil }
        if playCount >= 100_000_000 {
            return String(format: "%.1f亿播放", Double(playCount) / 100_000_000)
        }
        if playCount >= 10_000 {
            let wan = Double(playCount) / 10_000
            return wan >= 1000 ? String(format: "%.0f万播放", wan) : String(format: "%.1f万播放", wan)
        }
        return "\(playCount)播放"
    }

    static func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        return formatDuration(Int(seconds))
    }
}

struct UpProfile: Identifiable, Codable, Hashable {
    var mid: Int64
    var name: String
    var faceURL: String?
    var sign: String?
    var follower: Int
    var following: Int
    var id: Int64 { mid }
    var face: URL? {
        Track.httpsURL(faceURL)
    }
}

enum UpVideoOrder: String, CaseIterable, Identifiable {
    case pubdate
    case click
    var id: String { rawValue }
    var displayName: String { self == .pubdate ? "最新发布" : "最多播放" }
}

struct BiliPage: Identifiable, Codable, Hashable {
    var cid: Int64
    var page: Int
    var part: String
    var duration: Int
    var id: Int64 { cid }
}

enum AudioQuality: String, CaseIterable, Identifiable {
    case highest
    case saver
    var id: String { rawValue }
    var displayName: String { self == .highest ? "最高音质" : "省流" }
}

enum RepeatMode: String, CaseIterable {
    case off
    case all
    case one
    var displayName: String {
        switch self {
        case .off: return "不循环"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }
    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

enum AppError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}
