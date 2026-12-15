import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showUp = false

    private let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    private let sleepOptions = [15, 30, 45, 60, 90]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    cover
                    titleBlock
                    progressBlock
                    controlsBlock
                    optionsBlock
                    if player.pages.count > 1 {
                        pagesBlock
                    }
                }
                .padding()
            }
            .background(AppBackground())
            .navigationTitle("正在播放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("播放出错", isPresented: Binding(
                get: { player.errorMessage != nil },
                set: { if !$0 { player.errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { player.errorMessage = nil }
            } message: {
                Text(player.errorMessage ?? "")
            }
        }
    }

    private var cover: some View {
        // Fixed-aspect container; the image fills it via overlay so a wide
        // cover cannot expand the layout beyond the screen width.
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                AsyncImage(url: player.currentTrack?.cover) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        ZStack {
                            Color.primary.opacity(0.08)
                            Image(systemName: "moon.zzz.fill")
                                .font(.system(size: 56))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var titleBlock: some View {
        VStack(spacing: 6) {
            Text(player.currentTrack?.title ?? "未在播放")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            Button {
                showUp = true
            } label: {
                HStack(spacing: 2) {
                    Text(player.currentTrack?.author ?? "")
                    if player.currentTrack?.authorMid != nil {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(player.currentTrack?.authorMid == nil)
            .sheet(isPresented: $showUp) {
                if let track = player.currentTrack, let mid = track.authorMid {
                    NavigationStack {
                        UpView(mid: mid, initialName: track.author)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("关闭") { showUp = false }
                                }
                            }
                    }
                }
            }
            if player.isPreview {
                Text("充电·试听片段")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.18))
                    .foregroundStyle(.orange)
                    .clipShape(Capsule())
            }
            if let page = player.currentPage, player.pages.count > 1 {
                Text("P\(page.page) · \(page.part)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var progressBlock: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : player.currentTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(player.duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubbing = true
                        scrubValue = player.currentTime
                    } else {
                        scrubbing = false
                        player.seek(to: scrubValue)
                    }
                }
            )
            HStack {
                Text(Track.formatTime(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text(Track.formatTime(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var controlsBlock: some View {
        HStack(spacing: 36) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill").font(.title2)
            }

            Button {
                player.togglePlayPause()
            } label: {
                if player.isLoading {
                    ProgressView().controlSize(.large)
                } else {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 64))
                }
            }

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill").font(.title2)
            }
        }
        .foregroundStyle(.primary)
    }

    private var optionsBlock: some View {
        HStack(spacing: 8) {
            Button {
                player.repeatMode = player.repeatMode.next
            } label: {
                Label(player.repeatMode.displayName,
                      systemImage: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.caption)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .tint(player.repeatMode == .off ? .gray : Color(red: 0.62, green: 0.55, blue: 0.95))

            Button {
                player.shuffle.toggle()
            } label: {
                Label("随机", systemImage: "shuffle").font(.caption).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .tint(player.shuffle ? Color(red: 0.62, green: 0.55, blue: 0.95) : .gray)

            Menu {
                ForEach(rates, id: \.self) { rate in
                    Button {
                        player.setRate(rate)
                    } label: {
                        if player.rate == rate {
                            Label(rateText(rate), systemImage: "checkmark")
                        } else {
                            Text(rateText(rate))
                        }
                    }
                }
            } label: {
                Label(rateText(player.rate), systemImage: "speedometer").font(.caption).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)

            Menu {
                Button("关闭定时") { player.setSleepTimer(minutes: nil) }
                ForEach(sleepOptions, id: \.self) { minutes in
                    Button("\(minutes) 分钟后停止") {
                        player.setSleepTimer(minutes: minutes)
                    }
                }
            } label: {
                Label(sleepLabel, systemImage: "timer").font(.caption).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .tint(player.sleepRemaining == nil ? .gray : Color(red: 0.62, green: 0.55, blue: 0.95))

            if let track = player.currentTrack {
                Button {
                    library.toggleFavorite(track)
                } label: {
                    Image(systemName: library.isFavorite(track) ? "heart.fill" : "heart")
                        .foregroundStyle(library.isFavorite(track) ? .pink : .primary)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var sleepLabel: String {
        guard let remaining = player.sleepRemaining else { return "定时" }
        return Track.formatTime(remaining)
    }

    private func rateText(_ rate: Float) -> String {
        rate == 1 ? "1x" : String(format: "%gx", rate)
    }

    private var pagesBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("选集（共 \(player.pages.count) P）")
                .font(.headline)
            ForEach(player.pages) { page in
                Button {
                    player.playPage(page)
                } label: {
                    HStack {
                        Text("P\(page.page)")
                            .font(.caption.bold())
                            .frame(width: 36, alignment: .leading)
                        Text(page.part)
                            .lineLimit(1)
                        Spacer()
                        Text(Track.formatDuration(page.duration))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if player.currentPage?.cid == page.cid {
                            Image(systemName: "speaker.wave.2.fill")
                                .foregroundStyle(Color(red: 0.62, green: 0.55, blue: 0.95))
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }
}
