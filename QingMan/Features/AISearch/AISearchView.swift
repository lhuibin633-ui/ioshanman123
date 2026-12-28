import SwiftUI
import UIKit

@MainActor
final class AISearchViewModel: ObservableObject {
    @Published var messages: [AIChatMessage] = []
    @Published var inputText: String = ""
    @Published var isSearching: Bool = false
    @Published var clipboardURL: String? = nil

    let quickPrompts: [String] = [
        "推荐 5 部高分热血升级流韩漫及官方连载平台",
        "查询《我独自升级》完整信息与正版阅读入口",
        "推荐几部画风精美的现代恋爱/奇幻韩漫",
        "帮我按韩文名找对应的中文译名和连载状态",
    ]

    func refreshClipboardURL() {
        if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: str),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           url.host != nil {
            clipboardURL = str
        } else {
            clipboardURL = nil
        }
    }

    func clearConversation() {
        messages.removeAll()
    }

    func send(prompt: String? = nil, settingsStore: SettingsStore) {
        let raw = (prompt ?? inputText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !isSearching else { return }

        inputText = ""
        let historySnapshot = messages
        messages.append(AIChatMessage(role: .user, text: raw))
        isSearching = true

        let apiKey = settingsStore.geminiAPIKey
        let settings = settingsStore.settings

        Task {
            do {
                let response = try await GeminiSearchService.shared.searchManhwa(
                    query: raw,
                    history: historySnapshot,
                    apiKey: apiKey,
                    model: settings.geminiModel,
                    baseURL: settings.geminiBaseURL,
                    useGoogleSearch: settings.geminiUseGoogleSearch
                )
                self.messages.append(AIChatMessage(
                    role: .assistant,
                    text: response.text,
                    sources: response.sources
                ))
            } catch {
                self.messages.append(AIChatMessage(
                    role: .error,
                    text: error.localizedDescription
                ))
            }
            self.isSearching = false
        }
    }
}

struct AISearchView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @StateObject private var viewModel = AISearchViewModel()
    @State private var showGeminiConfig = false

    let onOpenURLInBrowser: (String) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 剪贴板直达横幅（从手机 Gemini App 复制网址切回轻漫即可一键打开）
                if let clipURL = viewModel.clipboardURL {
                    clipboardBanner(url: clipURL)
                }

                // 快捷联动栏（网页版 Gemini / 跳转手机 Gemini App）
                quickGeminiLinkBar

                if viewModel.messages.isEmpty {
                    emptyWelcomeView
                } else {
                    chatScrollView
                }

                inputComposerBar
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Gemini 找漫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !viewModel.messages.isEmpty {
                        Button("清空") {
                            viewModel.clearConversation()
                        }
                        .font(.subheadline)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showGeminiConfig = true
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(settingsStore.hasGeminiAPIKey ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text("配置")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                }
            }
            .sheet(isPresented: $showGeminiConfig) {
                GeminiConfigSheet()
                    .environmentObject(settingsStore)
            }
            .onAppear {
                viewModel.refreshClipboardURL()
            }
        }
    }

    private func clipboardBanner(url: String) -> some View {
        Button {
            onOpenURLInBrowser(url)
            viewModel.clipboardURL = nil
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard.fill")
                    .foregroundColor(.white)
                    .padding(7)
                    .background(Color.qmAccent)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测到剪贴板漫画网址 · 点此无广告打开")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(url)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.right.circle.fill")
                    .foregroundColor(.qmAccent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground))
            .overlay(Divider(), alignment: .bottom)
        }
        .buttonStyle(.plain)
    }

    private var quickGeminiLinkBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    onOpenURLInBrowser("https://gemini.google.com/app")
                } label: {
                    Label("内置浏览器打开 Gemini", systemImage: "sparkles")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color.qmAccentSecondary.opacity(0.14))
                        .foregroundColor(.qmAccentSecondary)
                        .clipShape(Capsule())
                }

                Button {
                    openPhoneGeminiApp()
                } label: {
                    Label("唤起手机 Gemini App", systemImage: "arrow.up.forward.app")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color(.secondarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(Capsule())
                }

                Button {
                    viewModel.refreshClipboardURL()
                } label: {
                    Label("读取剪贴板网址", systemImage: "link")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color(.secondarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(Color(.systemBackground))
        .overlay(Divider(), alignment: .bottom)
    }

    private var emptyWelcomeView: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [.qmAccent, .qmAccentSecondary],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 68, height: 68)
                        Image(systemName: "sparkles")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    Text("Gemini AI 联网找漫")
                        .font(.title3.bold())
                    Text("通过 Gemini 联网查到漫画网页后，点链接即可在内置无广告浏览器中自动提取高清条漫图片，一键进入纯净看漫模式。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    if !settingsStore.hasGeminiAPIKey {
                        Button {
                            showGeminiConfig = true
                        } label: {
                            Label("配置 Gemini API Key（支持联网搜索）", systemImage: "key.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(Color.qmAccent)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.top, 26)

                VStack(alignment: .leading, spacing: 10) {
                    Text("试试这样问")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 4)

                    ForEach(viewModel.quickPrompts, id: \.self) { prompt in
                        Button {
                            viewModel.send(prompt: prompt, settingsStore: settingsStore)
                        } label: {
                            HStack {
                                Text(prompt)
                                    .font(.subheadline)
                                    .foregroundColor(.primary)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(13)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
    }

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(viewModel.messages) { msg in
                        messageBubble(msg)
                            .id(msg.id)
                    }
                    if viewModel.isSearching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Gemini 正在联网检索韩漫信息与网页链接…")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .id("loading_row")
                    }
                }
                .padding(14)
            }
            .onChange(of: viewModel.messages.count) { _ in
                if let lastID = viewModel.messages.last?.id {
                    withAnimation {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func messageBubble(_ msg: AIChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 48)
                Text(msg.text)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        LinearGradient(
                            colors: [.qmAccent, .qmAccentSecondary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: msg.role == .error ? "exclamationmark.triangle.fill" : "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundColor(msg.role == .error ? .orange : .qmAccentSecondary)
                    Text(msg.role == .error ? "提示" : "Gemini 联网结果")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }

                Text(msg.text)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .textSelection(.enabled)

                if !msg.sources.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("相关网页（点击在无广告浏览器打开看漫）")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.secondary)
                            .padding(.top, 4)

                        ForEach(msg.sources) { source in
                            Button {
                                onOpenURLInBrowser(source.url)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "globe")
                                        .font(.subheadline)
                                        .foregroundColor(.qmAccent)
                                        .frame(width: 28, height: 28)
                                        .background(Color.qmAccent.opacity(0.12))
                                        .clipShape(Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.title)
                                            .font(.footnote.weight(.medium))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text(source.host)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("打开")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.qmAccent)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                .padding(10)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var inputComposerBar: some View {
        HStack(spacing: 10) {
            TextField("输入韩漫名、剧情或想找的类型…", text: $viewModel.inputText, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .submitLabel(.send)
                .onSubmit {
                    viewModel.send(settingsStore: settingsStore)
                }

            Button {
                viewModel.send(settingsStore: settingsStore)
            } label: {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(
                        viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSearching
                            ? Color.gray.opacity(0.45)
                            : Color.qmAccent
                    )
                    .clipShape(Circle())
            }
            .disabled(viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSearching)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
        .overlay(Divider(), alignment: .top)
    }

    private func openPhoneGeminiApp() {
        let pending = viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pending.isEmpty {
            UIPasteboard.general.string = pending
        }
        // 尝试唤起 iPhone 上的 Google / Gemini App，未安装则自动在内置浏览器打开 Gemini 网页版
        if let appURL = URL(string: "googleapp://"), UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
        } else {
            onOpenURLInBrowser("https://gemini.google.com/app")
        }
    }
}

/// Gemini API 配置面板（Keychain 安全存储）
struct GeminiConfigSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settingsStore: SettingsStore

    @State private var draftKey: String = ""
    @State private var draftBaseURL: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("粘贴你的 Google AI Studio API Key", text: $draftKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("模型选择", selection: $settingsStore.settings.geminiModel) {
                        ForEach(GeminiModelOption.allCases) { model in
                            Text(model.displayName).tag(model)
                        }
                    }
                    Toggle("启用 Google 实时联网搜索", isOn: $settingsStore.settings.geminiUseGoogleSearch)
                } header: {
                    Text("Gemini API")
                } footer: {
                    Text("API Key 仅保存在本机 iOS Keychain 中，不会上传到任何第三方服务器。开启联网搜索后，Gemini 会直接返回可点击的网页来源卡片。")
                }

                Section {
                    TextField("https://generativelanguage.googleapis.com", text: $draftBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("自定义接口地址（可选代理）")
                } footer: {
                    Text("默认使用官方域名；如果你配置了自建反代，可在此替换为你的代理地址。")
                }

                if !draftKey.isEmpty {
                    Section {
                        Button("清除已保存的 API Key", role: .destructive) {
                            draftKey = ""
                            settingsStore.geminiAPIKey = ""
                        }
                    }
                }
            }
            .navigationTitle("Gemini AI 配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        settingsStore.geminiAPIKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanBase = draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        settingsStore.settings.geminiBaseURL = cleanBase.isEmpty
                            ? "https://generativelanguage.googleapis.com"
                            : cleanBase
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                draftKey = settingsStore.geminiAPIKey
                draftBaseURL = settingsStore.settings.geminiBaseURL
            }
        }
    }
}
