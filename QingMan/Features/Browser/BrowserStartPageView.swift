import SwiftUI

struct BrowserStartPageView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @ObservedObject var viewModel: BrowserViewModel
    let latestComic: ComicBookRecord?
    let onResumeLatest: (ComicBookRecord) -> Void
    let onSwitchToAISearch: () -> Void

    @State private var queryText: String = ""

    private struct QuickSite: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let icon: String
        let color: Color
        let url: String
    }

    private let defaultSites: [QuickSite] = [
        QuickSite(title: "Gemini 网页", subtitle: "AI 联网找漫", icon: "sparkles", color: .qmAccentSecondary, url: "https://gemini.google.com/app"),
        QuickSite(title: "WEBTOON", subtitle: "正版条漫平台", icon: "rectangle.stack.fill", color: .green, url: "https://www.webtoons.com"),
        QuickSite(title: "AniList", subtitle: "韩漫数据库", icon: "books.vertical.fill", color: .blue, url: "https://anilist.co/search/manga?countryOfOrigin=KR"),
        QuickSite(title: "Google", subtitle: "全网检索", icon: "magnifyingglass.circle.fill", color: .orange, url: "https://www.google.com"),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // 品牌头图
                VStack(spacing: 6) {
                    Text("轻漫")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.qmAccent, .qmAccentSecondary],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    Text("无广告高清韩漫浏览器 · 打开漫画页自动提取原图")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.top, 26)

                // 居中搜索/网址输入栏
                HStack(spacing: 8) {
                    Menu {
                        ForEach(SearchEngineOption.allCases) { eng in
                            Button {
                                settingsStore.settings.searchEngine = eng
                            } label: {
                                Label(
                                    eng.displayName,
                                    systemImage: settingsStore.settings.searchEngine == eng ? "checkmark" : "magnifyingglass"
                                )
                            }
                        }
                    } label: {
                        Text(settingsStore.settings.searchEngine.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.qmAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.qmAccent.opacity(0.12))
                            .clipShape(Capsule())
                    }

                    TextField("输入网址或搜索韩漫…", text: $queryText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit {
                            submitSearch()
                        }

                    if !queryText.isEmpty {
                        Button {
                            queryText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        submitSearch()
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.title3)
                            .foregroundColor(.qmAccent)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)

                // 继续阅读卡片
                if let latestComic {
                    Button {
                        onResumeLatest(latestComic)
                    } label: {
                        HStack(spacing: 12) {
                            ComicAsyncThumbView(
                                urlString: latestComic.coverURL,
                                referer: latestComic.coverReferer
                            )
                            .frame(width: 48, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text("继续看漫")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.qmAccent)
                                Text(latestComic.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(latestComic.lastChapterTitle)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "play.circle.fill")
                                .font(.title2)
                                .foregroundColor(.qmAccent)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                }

                // 快捷宫格
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("快捷入口")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button {
                            onSwitchToAISearch()
                        } label: {
                            Label("AI 找漫助手", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.qmAccentSecondary)
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(defaultSites) { site in
                            Button {
                                viewModel.navigate(to: site.url)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: site.icon)
                                        .font(.title3)
                                        .foregroundColor(site.color)
                                        .frame(width: 36, height: 36)
                                        .background(site.color.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(site.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text(site.subtitle)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)

                // 用户收藏的快捷书签
                if !viewModel.bookmarks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("我的书签")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)

                        ForEach(viewModel.bookmarks.prefix(8)) { bm in
                            Button {
                                viewModel.navigate(to: bm.url)
                            } label: {
                                HStack {
                                    Image(systemName: "star.fill")
                                        .font(.caption)
                                        .foregroundColor(.orange)
                                    Text(bm.title)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(URL(string: bm.url)?.host ?? "")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 30)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func submitSearch() {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.navigate(to: trimmed, engine: settingsStore.settings.searchEngine)
    }
}
