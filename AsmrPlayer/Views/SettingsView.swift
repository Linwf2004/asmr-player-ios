import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showClearConfirm = false
    @State private var showLog = false
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        AppNavigationContainer {
            Form {
                Section("外观") {
                    Picker("外观模式", selection: $appearance) {
                        Text("跟随系统").tag("system")
                        Text("白天").tag("light")
                        Text("夜间").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }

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

                Section("诊断") {
                    Button("查看日志") { showLog = true }
                }

                Section("关于") {
                    HStack { Text("音源"); Spacer(); Text("B站").foregroundStyle(.secondary) }
                    HStack { Text("版本"); Spacer(); Text("1.0").foregroundStyle(.secondary) }
                    Text("B站接口为非官方接口，可能随时失效。音频流地址有有效期，播放失败时重新点一次即可刷新。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .hideScrollContentBackground()
            .background(AppBackground())
            .sheet(isPresented: $showLog) {
                LogView()
            }
            .confirmationDialog("确定清除全部播放历史？", isPresented: $showClearConfirm) {
                Button("清除", role: .destructive) { library.clearHistory() }
                Button("取消", role: .cancel) {}
            }
        }
    }
}


/// In-app log viewer (Settings → 诊断 → 查看日志): view, copy, share,
/// or clear the persisted log. Works on iOS 15 (no ShareLink).
struct LogView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var text = ""
    @State private var showShare = false
    @State private var copied = false

    var body: some View {
        AppNavigationContainer {
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button(copied ? "已复制" : "复制日志") {
                            UIPasteboard.general.string = text
                            copied = true
                        }
                        Button("分享日志") { showShare = true }
                        Button("清空日志", role: .destructive) {
                            AppLog.clear()
                            text = AppLog.read()
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .onAppear { text = AppLog.read() }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: [text])
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
