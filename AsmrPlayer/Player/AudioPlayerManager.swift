import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import ActivityKit

/// Bilibili audio playback: background audio, lock-screen Now Playing,
/// remote commands, queue, repeat/shuffle, rate, sleep timer with fade-out.
@MainActor
final class AudioPlayerManager: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var queue: [Track] = []
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var rate: Float = 1.0
    @Published var repeatMode: RepeatMode = .all
    @Published var shuffle = false
    @Published private(set) var pages: [BiliPage] = []
    @Published private(set) var currentPage: BiliPage?
    @Published private(set) var sleepRemaining: TimeInterval?
    @Published var errorMessage: String?

    private let player = AVPlayer()
    private var currentIndex: Int = -1
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var sleepTask: Task<Void, Never>?
    private var sleepEndDate: Date?
    private var artworkCache: [String: MPMediaItemArtwork] = [:]
    private var triedBackups: [URL] = []
    private var pendingBackups: [URL] = []
    private var currentStream: BilibiliService.AudioStream?
    private var hlsLoader: DashHLSLoader?
    private var statusObserver: NSKeyValueObservation?
    private var liveActivity: Activity<NowPlayingAttributes>?
    private var activityUpdateTask: Task<Void, Never>?
    private var coverDataCache: [String: Data] = [:]
    private var artworkLoading: Set<String> = []
    private var intentObservers: [NSObjectProtocol] = []
    var isFavoriteProvider: ((Track) -> Bool)?
    var onToggleFavorite: ((Track) -> Void)?

    init() {
        configureAudioSession()
        configureRemoteCommands()
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            // Best effort: end the Live Activity when the app is killed.
            // (If the app is suspended when swiped away, iOS may not deliver
            // this; the activity then goes stale on its own.)
            guard let activity = self?.liveActivity else { return }
            let semaphore = DispatchSemaphore(value: 0)
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 2)
        })
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: .asmrTogglePlayback, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
        })
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: .asmrNextTrack, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.next() }
        })
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: .asmrPreviousTrack, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.previous() }
        })
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: .asmrToggleFavorite, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let track = self.currentTrack else { return }
                self.onToggleFavorite?(track)
                self.updateNowPlaying()
            }
        })
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let itemDuration = self.player.currentItem?.duration.seconds,
                   itemDuration.isFinite, itemDuration > 0 {
                    self.duration = itemDuration
                }
                self.updateSleepRemaining()
            }
        }
    }

    // MARK: - Playback control

    func play(track: Track, in list: [Track]) {
        if track.isPaid {
            errorMessage = "充电专属视频，无法播放"
            return
        }
        let biliQueue = list.filter { $0.source == .bilibili }
        queue = biliQueue.isEmpty ? [track] : biliQueue
        currentIndex = queue.firstIndex(where: { $0.id == track.id }) ?? 0
        Task { await loadCurrent(page: nil) }
    }

    func playPage(_ page: BiliPage) {
        Task { await loadCurrent(page: page) }
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
            isPlaying = false
        } else {
            activateAudioSession()
            player.play()
            player.rate = rate
            isPlaying = true
        }
        updateNowPlaying()
    }

    func next(manual: Bool = true) {
        guard !queue.isEmpty else { return }
        if repeatMode == .one, !manual {
            seek(to: 0)
            player.play()
            player.rate = rate
            isPlaying = true
            return
        }
        var nextIndex: Int
        if shuffle, queue.count > 1 {
            // Random among playable (non-charge) tracks only.
            let candidates = queue.indices.filter { $0 != currentIndex && !queue[$0].isPaid }
            guard let picked = candidates.randomElement() else {
                errorMessage = "队列里剩下的都是充电专属视频，无法播放"
                return
            }
            nextIndex = picked
        } else {
            nextIndex = currentIndex + 1
            if nextIndex >= queue.count {
                if repeatMode == .off, !manual {
                    player.pause()
                    isPlaying = false
                    updateNowPlaying()
                    return
                }
                nextIndex = 0
            }
            // Skip known 充电 tracks so auto-advance never stalls on one.
            var scanned = 0
            while queue[nextIndex].isPaid, scanned < queue.count {
                scanned += 1
                nextIndex += 1
                if nextIndex >= queue.count {
                    if repeatMode == .off, !manual {
                        player.pause()
                        isPlaying = false
                        updateNowPlaying()
                        return
                    }
                    nextIndex = 0
                }
            }
            if queue[nextIndex].isPaid {
                errorMessage = "队列里剩下的都是充电专属视频，无法播放"
                isPlaying = false
                updateNowPlaying()
                return
            }
        }
        currentIndex = nextIndex
        Task { await loadCurrent(page: nil) }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        var prevIndex = (currentIndex - 1 + queue.count) % queue.count
        var scanned = 0
        while queue[prevIndex].isPaid, scanned < queue.count {
            scanned += 1
            prevIndex = (prevIndex - 1 + queue.count) % queue.count
        }
        if queue[prevIndex].isPaid {
            errorMessage = "队列里剩下的都是充电专属视频，无法播放"
            return
        }
        currentIndex = prevIndex
        Task { await loadCurrent(page: nil) }
    }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
        currentTime = max(0, seconds)
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        if isPlaying { player.rate = newRate }
        updateNowPlaying()
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        sleepEndDate = nil
        sleepRemaining = nil
        player.volume = 1
        guard let minutes else { return }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepEndDate = end
        sleepRemaining = TimeInterval(minutes * 60)
        sleepTask = Task { [weak self] in
            // Fade out over the last 30 seconds, then pause.
            let fadeStart = end.addingTimeInterval(-30)
            let wait = fadeStart.timeIntervalSinceNow
            if wait > 0 {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            for step in stride(from: 29, through: 0, by: -1) {
                if Task.isCancelled { return }
                await MainActor.run { self.player.volume = Float(step) / 30 }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.player.pause()
                self.player.volume = 1
                self.isPlaying = false
                self.sleepEndDate = nil
                self.sleepRemaining = nil
                self.updateNowPlaying()
            }
        }
    }

    private func updateSleepRemaining() {
        guard let sleepEndDate else { return }
        sleepRemaining = max(0, sleepEndDate.timeIntervalSinceNow)
    }

    // MARK: - Loading

    private func loadCurrent(page requestedPage: BiliPage?, notice: String? = nil) async {
        guard queue.indices.contains(currentIndex) else { return }
        let track = queue[currentIndex]
        guard let bvid = track.bvid else { return }
        currentTrack = track
        isLoading = true
        loadArtwork(for: track)
        updateNowPlaying()
        errorMessage = notice
        // 充电 backstop: list APIs flag most paid videos, but any that slip
        // through are caught here via the view API before fetching streams.
        // Identify, mark, prompt, and skip to the next playable track —
        // never try to bypass the payment lock.
        if requestedPage == nil,
           track.isPaid || await BilibiliService.shared.isChargeLocked(bvid: bvid) {
            queue[currentIndex].isCharge = true
            isLoading = false
            isPlaying = false
            if let nextPlayable = (1...queue.count)
                .map({ (currentIndex + $0) % queue.count })
                .first(where: { !queue[$0].isPaid }) {
                currentIndex = nextPlayable
                await loadCurrent(page: nil, notice: "已跳过充电专属视频，无法播放")
            } else {
                errorMessage = "充电专属视频，无法播放"
                updateNowPlaying()
            }
            return
        }
        currentTime = 0
        duration = Double(track.duration ?? 0)
        player.volume = 1
        do {
            if requestedPage == nil {
                pages = []
                currentPage = nil
                pages = try await BilibiliService.shared.pages(bvid: bvid)
            }
            let page = requestedPage ?? pages.first
            guard let page else { throw AppError.message("没有可播放的分P") }
            currentPage = page
            if page.duration > 0 { duration = Double(page.duration) }
            let quality = AudioQuality(rawValue: UserDefaults.standard.string(forKey: "audioQuality") ?? "") ?? .highest
            let stream = try await BilibiliService.shared.audioStream(bvid: bvid, cid: page.cid, quality: quality)
            currentStream = stream
            pendingBackups = stream.backups
            triedBackups = []
            try await startPlaying(url: stream.primary, track: track)
        } catch {
            isLoading = false
            isPlaying = false
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        updateNowPlaying()
    }

    private func startPlaying(url: URL, track: Track) async throws {
        guard let stream = currentStream else { throw AppError.message("音频流未就绪") }
        let headers = [
            "Referer": "https://www.bilibili.com/",
            "User-Agent": BilibiliService.userAgent
        ]
        // Bilibili DASH audio is a fragmented MP4 that AVPlayer cannot play
        // progressively; convert it to HLS via the sidx index instead.
        let loader = DashHLSLoader(remoteURL: url, headers: headers,
                                   initRange: stream.initRange, indexRange: stream.indexRange)
        let asset = try await loader.makeAsset()
        hlsLoader = loader
        let item = AVPlayerItem(asset: asset)
        observe(item: item)
        activateAudioSession()
        player.replaceCurrentItem(with: item)
        player.play()
        player.rate = rate
        isPlaying = true
        updateNowPlaying()
    }

    private func observe(item: AVPlayerItem) {
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.isLoading = false
                case .failed:
                    self.handleItemFailed(reason: item.error?.localizedDescription)
                default:
                    break
                }
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleItemEnded() }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleItemFailed() }
        }
    }

    private func handleItemEnded() {
        // Multi-part: advance to next part first, then next track in queue.
        if let currentPage, let index = pages.firstIndex(where: { $0.cid == currentPage.cid }),
           index + 1 < pages.count, repeatMode != .one {
            playPage(pages[index + 1])
            return
        }
        next(manual: false)
    }

    private func handleItemFailed(reason: String? = nil) {
        guard let track = currentTrack else { return }
        if let backup = pendingBackups.first(where: { !triedBackups.contains($0) }) {
            triedBackups.append(backup)
            Task {
                do { try await startPlaying(url: backup, track: track) }
                catch { handleItemFailed(reason: error.localizedDescription) }
            }
        } else {
            isPlaying = false
            isLoading = false
            errorMessage = "播放失败" + (reason.map { "：\($0)" } ?? "，音频流可能已过期，重新点一次试试")
            updateNowPlaying()
        }
    }

    // MARK: - Audio session / Now Playing / remote

    private func configureAudioSession() {
        activateAudioSession()
    }

    private func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            errorMessage = "音频会话初始化失败：\(error.localizedDescription)"
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }

    private func updateNowPlaying() {
        // Intentionally do not publish MPNowPlayingInfo: that is what drives
        // the system Dynamic Island / lock-screen card, and our Live Activity
        // replaces it. Remote commands stay enabled for AirPods etc.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        if let track = currentTrack {
            updateLiveActivity(track: track)
        } else {
            updateLiveActivity(track: nil)
        }
    }

    /// Our own Live Activity on the Dynamic Island / lock screen, replacing
    /// the system Now Playing island presentation.
    /// Start the Live Activity as soon as the app opens (placeholder state
    /// until a track plays); it ends when the app is terminated.
    func startLiveActivityIfNeeded() {
        updateNowPlaying()
    }

    private func updateLiveActivity(track: Track?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = NowPlayingAttributes.ContentState(
            title: track?.title ?? "静听 ASMR",
            author: track?.author ?? "选一首开始助眠",
            isPlaying: track != nil && isPlaying,
            elapsed: track == nil ? 0 : currentTime,
            duration: track == nil ? 0 : (duration > 0 ? duration : Double(track?.duration ?? 0)),
            updatedAt: Date(),
            isFavorite: track.map { isFavoriteProvider?($0) ?? false } ?? false,
            coverData: track.flatMap { coverDataCache[$0.id] }
        )
        let content = ActivityContent(state: state, staleDate: nil)
        if let liveActivity {
            // Serialize updates: concurrent update() calls can land out of
            // order and resurrect the previous track's title.
            activityUpdateTask?.cancel()
            activityUpdateTask = Task { await liveActivity.update(content) }
        } else {
            liveActivity = try? Activity.request(
                attributes: NowPlayingAttributes(),
                content: content,
                pushType: nil
            )
        }
    }

    func endLiveActivity() {
        guard let liveActivity else { return }
        self.liveActivity = nil
        Task { await liveActivity.end(nil, dismissalPolicy: .immediate) }
    }

    /// Live Activity state is capped at 4 KB total (title/author included),
    /// so the cover thumbnail must fit in ~2.4 KB. Detailed Bilibili covers
    /// easily exceed that at 72px, so shrink size/quality adaptively instead
    /// of discarding the cover outright.
    private static func thumbnailData(_ image: UIImage) -> Data? {
        let attempts: [(side: CGFloat, quality: CGFloat)] = [
            (96, 0.5), (84, 0.45), (72, 0.5), (64, 0.45), (56, 0.4), (48, 0.35),
            (40, 0.3), (32, 0.25), (28, 0.18), (24, 0.12),
            (20, 0.1), (16, 0.08)
        ]
        var smallest: Data?
        for attempt in attempts {
            let size = CGSize(width: attempt.side, height: attempt.side)
            let renderer = UIGraphicsImageRenderer(size: size)
            let scaled = renderer.image { _ in
                let scale = max(size.width / image.size.width, size.height / image.size.height)
                let w = image.size.width * scale
                let h = image.size.height * scale
                image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
            }
            guard let data = scaled.jpegData(compressionQuality: attempt.quality) else { continue }
            if data.count <= 2400 { return data }
            smallest = data
        }
        // The 16px attempt is far below the cap in practice; only return a
        // fallback that still fits, so the activity update is never rejected.
        return smallest.flatMap { $0.count <= 2400 ? $0 : nil }
    }

    private func loadArtwork(for track: Track) {
        // Retry whenever the island thumbnail is missing, even if the full
        // artwork loaded before (previously a failed thumbnail was final).
        guard coverDataCache[track.id] == nil,
              !artworkLoading.contains(track.id),
              let url = track.cover else { return }
        artworkLoading.insert(track.id)
        Task { [weak self] in
            var request = URLRequest(url: url)
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            request.setValue(BilibiliService.userAgent, forHTTPHeaderField: "User-Agent")
            let image: UIImage? = await {
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                return UIImage(data: data)
            }()
            await MainActor.run {
                guard let self else { return }
                self.artworkLoading.remove(track.id)
                guard let image else { return }
                self.artworkCache[track.id] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                if let thumb = Self.thumbnailData(image) {
                    self.coverDataCache[track.id] = thumb
                }
                if self.currentTrack?.id == track.id {
                    self.updateNowPlaying()
                }
            }
        }
    }
}
