import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var favorites: [Track] = []
    @Published private(set) var history: [Track] = []
    @Published private(set) var followedUps: [UpProfile] = []
    @Published var audioQuality: AudioQuality {
        didSet { UserDefaults.standard.set(audioQuality.rawValue, forKey: "audioQuality") }
    }

    private let favoritesURL: URL
    private let historyURL: URL
    private let followedUpsURL: URL
    private let maxHistory = 200

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        favoritesURL = dir.appendingPathComponent("favorites.json")
        historyURL = dir.appendingPathComponent("history.json")
        followedUpsURL = dir.appendingPathComponent("followed-ups.json")
        audioQuality = AudioQuality(rawValue: UserDefaults.standard.string(forKey: "audioQuality") ?? "") ?? .highest
        favorites = Self.load(from: favoritesURL)
        favoriteIDs = Set(favorites.map(\.id))
        history = Self.load(from: historyURL)
        followedUps = Self.loadUps(from: followedUpsURL)
    }

    private var favoriteIDs: Set<String> = []

    func isFavorite(_ track: Track) -> Bool {
        favoriteIDs.contains(track.id)
    }

    func toggleFavorite(_ track: Track) {
        if isFavorite(track) {
            favorites.removeAll { $0.id == track.id }
            favoriteIDs.remove(track.id)
        } else {
            favorites.insert(track, at: 0)
            favoriteIDs.insert(track.id)
        }
        Self.save(favorites, to: favoritesURL)
    }

    func addHistory(_ track: Track) {
        history.removeAll { $0.id == track.id }
        history.insert(track, at: 0)
        if history.count > maxHistory {
            history = Array(history.prefix(maxHistory))
        }
        Self.save(history, to: historyURL)
    }

    func isFollowing(_ mid: Int64) -> Bool {
        followedUps.contains { $0.mid == mid }
    }

    func toggleFollow(_ profile: UpProfile) {
        if isFollowing(profile.mid) {
            followedUps.removeAll { $0.mid == profile.mid }
        } else {
            followedUps.insert(profile, at: 0)
        }
        Self.saveUps(followedUps, to: followedUpsURL)
    }

    func clearHistory() {
        history = []
        Self.save(history, to: historyURL)
    }

    private static func load(from url: URL) -> [Track] {
        guard let data = try? Data(contentsOf: url),
              let tracks = try? JSONDecoder().decode([Track].self, from: data) else {
            return []
        }
        return tracks
    }

    private static func loadUps(from url: URL) -> [UpProfile] {
        guard let data = try? Data(contentsOf: url),
              let ups = try? JSONDecoder().decode([UpProfile].self, from: data) else {
            return []
        }
        return ups
    }

    private static func saveUps(_ ups: [UpProfile], to url: URL) {
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(ups) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func save(_ tracks: [Track], to url: URL) {
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(tracks) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}
