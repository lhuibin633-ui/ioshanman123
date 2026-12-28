import SwiftUI

struct ComicReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settingsStore: SettingsStore
    @State private var blockedPatternsText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("阅读模式与画布") {
                    Picker("翻页方式", selection: $settingsStore.settings.readingMode) {
                        ForEach(ComicReadingMode.allCases) { mode in
                            Label(mode.displayName, systemImage: mode.iconName).tag(mode)
                        }
                    }

                    Picker("背景底色", selection: $settingsStore.settings.canvasTheme) {
                        ForEach(ComicCanvasTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("条漫排版与显示") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("画面左右留白")
                            Spacer()
                            Text("\(Int(settingsStore.settings.horizontalInsetPercent))%")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsStore.settings.horizontalInsetPercent, in: 0...15, step: 1)
                            .tint(Color.qmAccent)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("分镜间距（0 为完全无缝）")
                            Spacer()
                            Text("\(Int(settingsStore.settings.panelSpacing)) pt")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsStore.settings.panelSpacing, in: 0...16, step: 2)
                            .tint(Color.qmAccent)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("夜间柔和压暗遮罩")
                            Spacer()
                            Text("\(Int(settingsStore.settings.brightnessLevel * 100))%")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsStore.settings.brightnessLevel, in: 0.35...1.0, step: 0.05)
                            .tint(Color.qmAccent)
                    }
                }

                Section("连续看漫与滚屏") {
                    Toggle("条漫触底自动连播下一话", isOn: $settingsStore.settings.seamlessNextChapter)
                    Toggle("阅读时保持屏幕常亮", isOn: $settingsStore.settings.keepScreenAwake)
                    Toggle("底部显示极简页码状态条", isOn: $settingsStore.settings.showBottomStatusBar)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("自动滚屏速度")
                            Spacer()
                            Text("\(Int(settingsStore.settings.autoScrollSpeed)) pt/s")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsStore.settings.autoScrollSpeed, in: 20...240, step: 5)
                            .tint(Color.qmAccent)
                    }
                }

                Section {
                    TextEditor(text: $blockedPatternsText)
                        .frame(minHeight: 88)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("自定义屏蔽广告图片规则（每行一条）")
                } footer: {
                    Text("若个别站点在话首或话尾插入了固定广告图，可填入其图片 URL 关键词或 /正则表达式/，保存后即自动过滤。")
                }
            }
            .navigationTitle("看漫设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        let lines = blockedPatternsText
                            .components(separatedBy: .newlines)
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        settingsStore.settings.customBlockedImagePatterns = lines
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                blockedPatternsText = settingsStore.settings.customBlockedImagePatterns.joined(separator: "\n")
            }
        }
    }
}
