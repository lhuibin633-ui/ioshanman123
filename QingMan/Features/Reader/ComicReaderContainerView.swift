import SwiftUI
import UIKit

struct ComicReaderContainerView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService

    let payload: ComicReaderLaunchPayload
    let onExit: (ComicChapter?) -> Void
    let onOpenSourceURL: (String) -> Void

    @StateObject private var viewModel: ComicReaderViewModel
    @State private var showTocSheet = false
    @State private var showSettingsSheet = false
    @State private var showOfflineSheet = false

    @MainActor
    init(
        payload: ComicReaderLaunchPayload,
        onExit: @escaping (ComicChapter?) -> Void,
        onOpenSourceURL: @escaping (String) -> Void
    ) {
        self.payload = payload
        self.onExit = onExit
        self.onOpenSourceURL = onOpenSourceURL
        _viewModel = StateObject(wrappedValue: ComicReaderViewModel(payload: payload))
    }

    var body: some View {
        ZStack {
            settingsStore.settings.canvasTheme.backgroundColor
                .ignoresSafeArea()

            if let chapter = viewModel.currentChapter {
                readerBody(for: chapter)
            } else if viewModel.isLoadingChapter {
                VStack(spacing: 14) {
                    ProgressView()
                        .scaleEffect(1.2)
                        .tint(Color.qmAccent)
                    Text("正在提取高清漫画原图…")
                        .font(.subheadline)
                        .foregroundColor(settingsStore.settings.canvasTheme.foregroundColor)
                }
            } else if let error = viewModel.errorMessage {
                VStack(spacing: 16) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 40))
                        .foregroundColor(.qmAccent)
                    Text(error)
                        .font(.subheadline)
                        .foregroundColor(settingsStore.settings.canvasTheme.foregroundColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)

                    HStack(spacing: 12) {
                        Button("重试提取") {
                            Task {
                                await viewModel.loadChapter(
                                    url: payload.chapterURL,
                                    referer: nil,
                                    settings: settingsStore.settings
                                )
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.qmAccent)

                        Button("原网页查看") {
                            onOpenSourceURL(payload.chapterURL)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button("返回") {
                        onExit(nil)
                    }
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.top, 8)
                }
            }

            // 深夜低亮度柔光压暗遮罩（不拦截手势）
            if settingsStore.settings.brightnessLevel < 0.99 {
                Color.black
                    .opacity(max(0, min(0.65, 1.0 - settingsStore.settings.brightnessLevel)))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // 常驻底部极简页码状态条（未呼出 HUD 时显示）
            if settingsStore.settings.showBottomStatusBar,
               !viewModel.showHUD,
               let chapter = viewModel.currentChapter {
                VStack {
                    Spacer()
                    HStack {
                        Text(chapter.title)
                            .lineLimit(1)
                        Spacer()
                        Text("\(viewModel.currentPageIndex + 1) / \(max(1, chapter.pages.count))")
                            .monospacedDigit()
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.white.opacity(0.82))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Capsule())
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                }
                .allowsHitTesting(false)
            }

            // 顶部/底部 HUD 交互控制栏
            if viewModel.showHUD {
                ComicReaderHUD(
                    viewModel: viewModel,
                    onClose: { onExit(viewModel.currentChapter) },
                    onOpenSourceURL: onOpenSourceURL,
                    onShowToc: { showTocSheet = true },
                    onShowSettings: { showSettingsSheet = true },
                    onShowOfflineSheet: { showOfflineSheet = true }
                )
                .transition(.opacity)
            }

            // 浮动提示 Toast
            if let toast = viewModel.statusToast {
                VStack {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.top, 64)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!viewModel.showHUD)
        .animation(.easeInOut(duration: 0.2), value: viewModel.showHUD)
        .sheet(isPresented: $showTocSheet) {
            ComicTocDrawerView(viewModel: viewModel) { item in
                Task {
                    await viewModel.loadChapter(
                        url: item.url,
                        referer: viewModel.currentChapter?.url,
                        settings: settingsStore.settings
                    )
                }
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            ComicReaderSettingsSheet()
                .environmentObject(settingsStore)
        }
        .sheet(isPresented: $showOfflineSheet) {
            ComicOfflineDownloadSheet(viewModel: viewModel)
                .environmentObject(settingsStore)
                .environmentObject(cacheService)
        }
        .task {
            await viewModel.bootstrap(payload: payload, settings: settingsStore.settings)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settingsStore.settings.keepScreenAwake
        }
        .onChange(of: settingsStore.settings.keepScreenAwake) { keep in
            UIApplication.shared.isIdleTimerDisabled = keep
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    @ViewBuilder
    private func readerBody(for chapter: ComicChapter) -> some View {
        switch settingsStore.settings.readingMode {
        case .webtoonStrip:
            WebtoonStripReaderView(
                chapter: chapter,
                settings: settingsStore.settings,
                isAutoScrolling: viewModel.isAutoScrolling,
                scrollToPageRequest: viewModel.scrollToPageRequest,
                onTapToggleHUD: {
                    viewModel.showHUD.toggle()
                },
                onVisiblePageChanged: { pageIdx, offsetY in
                    viewModel.updateVisiblePageIndex(pageIdx, scrollOffsetY: offsetY)
                },
                onPauseAutoScroll: {
                    viewModel.isAutoScrolling = false
                },
                onRequestNextChapter: {
                    Task { await viewModel.goToNextChapter(settings: settingsStore.settings) }
                },
                onRequestPrevChapter: {
                    Task { await viewModel.goToPreviousChapter(settings: settingsStore.settings) }
                }
            )
            .ignoresSafeArea()

        case .pagedLTR, .pagedRTL:
            PagedComicReaderView(
                chapter: chapter,
                isRTL: settingsStore.settings.readingMode == .pagedRTL,
                canvasTheme: settingsStore.settings.canvasTheme,
                currentPageIndex: Binding(
                    get: { viewModel.currentPageIndex },
                    set: { newVal in viewModel.updateVisiblePageIndex(newVal) }
                ),
                onTapToggleHUD: {
                    viewModel.showHUD.toggle()
                },
                onRequestNextChapter: {
                    Task { await viewModel.goToNextChapter(settings: settingsStore.settings) }
                },
                onRequestPrevChapter: {
                    Task { await viewModel.goToPreviousChapter(settings: settingsStore.settings) }
                }
            )
            .ignoresSafeArea()
        }
    }
}
