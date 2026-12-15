import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section("播放") {
                    Picker("音质偏好", selection: $library.audioQuality) {
                        ForEach(AudioQuality.allCases) { quality in
                            Text(quality.displayName).tag(quality)
                        }
                    }
                    Text("最高音质优先选码率最高的音频流（约 320kbps）；省流选最低码率。切换后下一首生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("数据") {
                    Button("清除播放历史", role: .destructive) {
                        showClearConfirm = true
                    }
                }

                Section("关于") {
                    LabeledContent("音源", value: "B站")
                    LabeledContent("版本", value: "1.0")
                    Text("B站接口为非官方接口，可能随时失效。音频流地址有有效期，播放失败时重新点一次即可刷新。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .scrollContentBackground(.hidden)
            .background(LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.14), .black],
                                       startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
            .confirmationDialog("确定清除全部播放历史？", isPresented: $showClearConfirm) {
                Button("清除", role: .destructive) { library.clearHistory() }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
