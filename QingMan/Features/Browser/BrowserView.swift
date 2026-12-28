import SwiftUI

struct BrowserView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @ObservedObject var viewModel: BrowserViewModel
    let latestComic: ComicBookRecord?
    let onEnterReader: (ComicChapter) -> Void
    let onResumeLatest: (ComicBookRecord) -> Void
    let onSwitchToAISearch: () -> Void

    @State private var showBookmarksSheet = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // 顶部加载进度条
            if viewModel.isLoading && !viewModel.isShowingStartPage {
                ProgressView(value: viewModel.estimatedProgress)
                    .progressViewStyle(.linear)
                    .tint(Color.qmAccent)
            }

            // 内容区：首页 或 WKWebView
            ZStack(alignment: .bottom) {
                if viewModel.isShowingStartPage {
                    BrowserStartPageView(
                        viewModel: viewModel,
                        latestComic: latestComic,
                        onResumeLatest: onResumeLatest,
                        onSwitchToAISearch: onSwitchToAISearch
                    )
                } else {
                    ComicWebView(
                        viewModel: viewModel,
                        adBlockEnabled: settingsStore.settings.adBlockEnabled
                    )
                }

                // 顶部/底部浮动提示 Toast
                if let toast = viewModel.statusToast {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.bottom, viewModel.showComicBanner ? 98 : 16)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                // 夸克风智能漫画识别胶囊
                if viewModel.showComicBanner, let chapter = viewModel.detectedChapter, !viewModel.isShowingStartPage {
                    comicModeBanner(chapter: chapter)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: viewModel.showComicBanner)

            // 底部单手胶囊操作栏
            bottomToolbar
        }
        .sheet(isPresented: $showBookmarksSheet) {
            BookmarksHistorySheet(viewModel: viewModel) { url in
                viewModel.navigate(to: url)
            }
        }
        .onAppear {
            viewModel.onAutoEnterComicMode = { chapter in
                onEnterReader(chapter)
            }
        }
    }

    private func comicModeBanner(chapter: ComicChapter) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    onEnterReader(chapter)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.stack.fill")
                            .font(.subheadline.weight(.bold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("进入纯净高清看漫模式")
                                .font(.subheadline.weight(.bold))
                            Text("已识别 \(chapter.pages.count) 张原图 · 零广告条漫无缝滚屏")
                                .font(.caption2)
                                .opacity(0.92)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        LinearGradient(
                            colors: [.qmAccent, .qmAccentSecondary],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .qmAccent.opacity(0.32), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
            }

            HStack {
                Toggle(isOn: Binding(
                    get: { viewModel.autoEnterThisHost },
                    set: { viewModel.toggleAutoEnterForCurrentHost($0) }
                )) {
                    Text("记住本站自动进入看漫模式")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
        }
    }

    private var bottomToolbar: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 30, height: 34)
            }
            .disabled(viewModel.isShowingStartPage)

            Button {
                viewModel.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 28, height: 34)
            }
            .disabled(!viewModel.canGoForward || viewModel.isShowingStartPage)

            // 居中地址胶囊
            HStack(spacing: 6) {
                if !viewModel.isShowingStartPage {
                    Image(systemName: settingsStore.settings.adBlockEnabled ? "shield.checkered" : "globe")
                        .font(.caption)
                        .foregroundColor(settingsStore.settings.adBlockEnabled ? .green : .secondary)
                }

                TextField("输入网址或搜索", text: $viewModel.addressInput)
                    .font(.footnote)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($addressFocused)
                    .submitLabel(.go)
                    .onSubmit {
                        viewModel.navigate(to: viewModel.addressInput, engine: settingsStore.settings.searchEngine)
                        addressFocused = false
                    }

                if !viewModel.isShowingStartPage {
                    Button {
                        viewModel.reloadOrStop()
                    } label: {
                        Image(systemName: viewModel.isLoading ? "xmark" : "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(.secondarySystemBackground))
            .clipShape(Capsule())

            // 手动提取本页漫画图片按钮（解决懒加载/动态页）
            if !viewModel.isShowingStartPage {
                Button {
                    if let ch = viewModel.detectedChapter {
                        onEnterReader(ch)
                    } else {
                        viewModel.manualForceDetect()
                    }
                } label: {
                    Image(systemName: viewModel.detectedChapter != nil ? "photo.stack.fill" : "viewfinder")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(viewModel.detectedChapter != nil ? .qmAccent : .primary)
                        .frame(width: 30, height: 34)
                }
            }

            // 更多菜单（书签、广告拦截、主页）
            Menu {
                if !viewModel.isShowingStartPage {
                    Button {
                        viewModel.manualForceDetect()
                    } label: {
                        Label("深度扫描本页高清图", systemImage: "viewfinder")
                    }
                    Button {
                        viewModel.toggleBookmarkCurrentPage()
                    } label: {
                        Label(
                            viewModel.isCurrentPageBookmarked ? "取消收藏此页" : "收藏当前网址",
                            systemImage: viewModel.isCurrentPageBookmarked ? "star.slash" : "star"
                        )
                    }
                    Button {
                        viewModel.goHome()
                    } label: {
                        Label("返回发现首页", systemImage: "house")
                    }
                    Divider()
                }

                Button {
                    showBookmarksSheet = true
                } label: {
                    Label("书签与历史", systemImage: "book")
                }

                Button {
                    settingsStore.settings.adBlockEnabled.toggle()
                    viewModel.showToast(settingsStore.settings.adBlockEnabled ? "已开启广告拦截" : "已暂停广告拦截")
                } label: {
                    Label(
                        settingsStore.settings.adBlockEnabled ? "关闭广告拦截" : "开启广告拦截",
                        systemImage: settingsStore.settings.adBlockEnabled ? "shield.slash" : "shield.checkered"
                    )
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 30, height: 34)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(.systemBackground))
        .overlay(Divider(), alignment: .top)
    }
}
