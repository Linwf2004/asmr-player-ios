import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct AsmrPlayerWidgetBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 16.1, *) {
            NowPlayingLiveActivity()
        } else {
            // iOS 15: no Live Activities; a plain static widget keeps the
            // extension valid. Lock-screen controls use Now Playing.
            PlaceholderWidget()
        }
    }
}

struct PlaceholderEntry: TimelineEntry { let date = Date() }

struct PlaceholderProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlaceholderEntry { PlaceholderEntry() }
    func getSnapshot(in context: Context, completion: @escaping (PlaceholderEntry) -> Void) {
        completion(PlaceholderEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PlaceholderEntry>) -> Void) {
        completion(Timeline(entries: [PlaceholderEntry()], policy: .never))
    }
}

struct PlaceholderWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AsmrPlayerPlaceholder", provider: PlaceholderProvider()) { _ in
            VStack(spacing: 6) {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(Color(red: 0.62, green: 0.55, blue: 0.95))
                Text("静听 ASMR").font(.caption.bold())
            }
            .widgetURL(URL(string: "jingtingasmr://player"))
        }
        .configurationDisplayName("静听 ASMR")
        .description("打开静听 ASMR")
        .supportedFamilies([.systemSmall])
    }
}

@available(iOS 16.1, *)
struct NowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            // Lock screen / banner presentation.
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    artwork(context.state, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.title)
                            .font(.callout.bold())
                            .lineLimit(1)
                        Text(context.state.author)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(height: 56, alignment: .leading)
                    Spacer(minLength: 0)
                }
                progress(context.state)
                controls(context.state)
            }
            .padding()
            .activityBackgroundTint(Color(red: 0.10, green: 0.09, blue: 0.20))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(URL(string: "jingtingasmr://player"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    artwork(context.state, size: 56)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.title)
                            .font(.callout.bold())
                            .lineLimit(1)
                        Text(context.state.author)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    // Fixed height matching the artwork keeps the expanded
                    // island from resizing between states; leading padding
                    // shifts the title right to give the cover more room.
                    .frame(height: 56, alignment: .leading)
                    .padding(.leading, 8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 5) {
                        progress(context.state)
                        controls(context.state)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                }
            } compactLeading: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(Color(red: 0.62, green: 0.55, blue: 0.95))
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(Color(red: 0.62, green: 0.55, blue: 0.95))
            } minimal: {
                Image(systemName: context.state.isPlaying ? "waveform" : "moon.zzz.fill")
                    .foregroundStyle(Color(red: 0.62, green: 0.55, blue: 0.95))
            }
            .widgetURL(URL(string: "jingtingasmr://player"))
            .keylineTint(Color(red: 0.62, green: 0.55, blue: 0.95))
        }
    }

    @ViewBuilder
    private func artwork(_ state: NowPlayingAttributes.ContentState, size: CGFloat) -> some View {
        if let data = state.coverData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22)
                    .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.20, blue: 0.55),
                                                  Color(red: 0.45, green: 0.35, blue: 0.85)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "headphones")
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }

    @ViewBuilder
    private func controls(_ state: NowPlayingAttributes.ContentState) -> some View {
        if #available(iOS 17.0, *) {
            HStack(spacing: 36) {
                Button(intent: PreviousTrackIntent()) {
                    Image(systemName: "backward.fill").font(.title3)
                }
                .buttonStyle(.plain)
                Button(intent: TogglePlaybackIntent()) {
                    Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                .buttonStyle(.plain)
                Button(intent: NextTrackIntent()) {
                    Image(systemName: "forward.fill").font(.title3)
                }
                .buttonStyle(.plain)
                Button(intent: ToggleFavoriteIntent()) {
                    Image(systemName: state.isFavorite ? "heart.fill" : "heart")
                        .font(.title3)
                        .foregroundStyle(state.isFavorite ? .pink : .primary)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .foregroundStyle(.primary)
        } else {
            // iOS 16.1: Live Activity buttons need iOS 17; show state only,
            // tapping the activity opens the app player.
            HStack(spacing: 36) {
                Image(systemName: "backward.fill").font(.title3)
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                Image(systemName: "forward.fill").font(.title3)
                Image(systemName: state.isFavorite ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(state.isFavorite ? .pink : .primary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private func progress(_ state: NowPlayingAttributes.ContentState) -> some View {
        Group {
        if state.duration > 0 {
            if state.isPlaying {
                let start = state.updatedAt.addingTimeInterval(-state.elapsed)
                let end = start.addingTimeInterval(state.duration)
                ProgressView(timerInterval: start...end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.linear)
                .tint(Color(red: 0.62, green: 0.55, blue: 0.95))
            } else {
                ProgressView(value: min(state.elapsed / state.duration, 1))
                    .progressViewStyle(.linear)
                    .tint(Color(red: 0.62, green: 0.55, blue: 0.95))
            }
        }
        }
        .frame(height: 6)
    }
}
