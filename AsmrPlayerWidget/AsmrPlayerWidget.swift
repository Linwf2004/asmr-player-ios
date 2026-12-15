import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct AsmrPlayerWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingLiveActivity()
    }
}

struct NowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            // Lock screen / banner presentation.
            HStack(spacing: 12) {
                artwork
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text(context.state.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    progress(context.state)
                }
                Spacer(minLength: 0)
                controls(context.state)
            }
            .padding()
            .activityBackgroundTint(Color(red: 0.10, green: 0.09, blue: 0.20))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(URL(string: "jingtingasmr://player"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    artwork
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Text(context.state.author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    controls(context.state)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    progress(context.state)
                        .padding(.horizontal, 4)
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

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.20, blue: 0.55),
                                              Color(red: 0.45, green: 0.35, blue: 0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "headphones")
                .foregroundStyle(.white)
        }
        .frame(width: 48, height: 48)
    }

    private func controls(_ state: NowPlayingAttributes.ContentState) -> some View {
        HStack(spacing: 14) {
            Button(intent: TogglePlaybackIntent()) {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            Button(intent: NextTrackIntent()) {
                Image(systemName: "forward.fill")
                    .font(.body)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.primary)
    }

    @ViewBuilder
    private func progress(_ state: NowPlayingAttributes.ContentState) -> some View {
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
}
