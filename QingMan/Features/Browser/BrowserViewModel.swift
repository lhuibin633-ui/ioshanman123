import Foundation
import SwiftUI
import WebKit

@MainActor
public final class BrowserViewModel: ObservableObject {
    @Published public var isShowingStartPage: Bool = true
    @Published public var currentURLString: String = ""
    @Published public var addressInput: String = ""
    @Published public var pageTitle: String = ""
    @Published public var isLoading: Bool = false
    @Published public var estimatedProgress: Double = 0
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false

    @Published public var detectedChapter: ComicChapter?
    @Published public var showComicBanner: Bool = false
    @Published public var autoEnterThisHost: Bool = false
    @Published public var statusToast: String?

    @Published public var bookmarks: [BookmarkItem] = []
    @Published public var history: [BrowsingHistoryItem] = []

    public weak var webView: WKWebView?
    public var onAutoEnterComicMode: ((ComicChapter) -> Void)?

    private var detectTask: Task<Void, Never>?
    private var recentlyExitedURLKey: String?
    private var recentlyExitedTimestamp: Date = .distantPast
    private var lastBrowsedTocURL: String?
    private var lastBrowsedTocHost: String?

    public init() {}

    public func loadStoredData() async {
        bookmarks = await DatabaseManager.shared.fetchBookmarks()
        history = await DatabaseManager.shared.fetchHistory()
    }

    public func markRecentlyExited(url: String) {
        recentlyExitedURLKey = ComicChapter.normalizeURLKey(url) ?? url
        recentlyExitedTimestamp = Date()
    }

    public func navigate(to rawInput: String, engine: SearchEngineOption? = nil) {
        let activeEngine = engine ?? SettingsStore.shared.settings.searchEngine
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let finalURLString: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            finalURLString = trimmed
        } else if !trimmed.contains(" ") && trimmed.contains(".") {
            finalURLString = "https://\(trimmed)"
        } else {
            finalURLString = activeEngine.searchURL(for: trimmed)
        }

        guard let url = URL(string: finalURLString) else { return }
        isShowingStartPage = false
        currentURLString = finalURLString
        addressInput = finalURLString
        detectedChapter = nil
        showComicBanner = false
        webView?.load(URLRequest(url: url))
    }

    public func goHome() {
        isShowingStartPage = true
        detectedChapter = nil
        showComicBanner = false
        addressInput = ""
    }

    public func goBack() {
        if let wv = webView, wv.canGoBack {
            wv.goBack()
        } else {
            goHome()
        }
    }

    public func goForward() {
        webView?.goForward()
    }

    public func reloadOrStop() {
        guard let wv = webView else { return }
        if wv.isLoading {
            wv.stopLoading()
        } else {
            wv.reload()
        }
    }

    /// 用户手动触发深度扫描（适用于懒加载较慢或首屏未完全渲染的韩漫页面）
    public func manualForceDetect() {
        guard let wv = webView, !isShowingStartPage else { return }
        showToast("正在扫描页面高清漫画图片…")
        Task {
            _ = try? await wv.evaluateJavaScript("window.__qmTriggerLazyLoad && window.__qmTriggerLazyLoad();")
            try? await Task.sleep(nanoseconds: 550_000_000)
            _ = try? await wv.evaluateJavaScript("window.__qmTriggerDetect && window.__qmTriggerDetect();")
        }
    }

    public func didCommitNavigation(url: String) {
        detectedChapter = nil
        showComicBanner = false
        if !url.isEmpty && url != "about:blank" {
            currentURLString = url
            addressInput = url
        }
    }

    public func didFinishNavigation(url: String, title: String) {
        guard !isShowingStartPage, !url.isEmpty, url != "about:blank" else { return }
        currentURLString = url
        addressInput = url
        if !title.isEmpty { pageTitle = title }

        Task {
            await DatabaseManager.shared.recordHistory(url: url, title: title)
            history = await DatabaseManager.shared.fetchHistory()
        }

        scheduleDetectionPasses()
    }

    private func scheduleDetectionPasses() {
        detectTask?.cancel()
        detectTask = Task { [weak self] in
            // 漫画站图片常延迟加载，分别在 0.6s 和 2.0s 各扫描一次
            for delayNs in [UInt64(600_000_000), UInt64(1_500_000_000)] {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self, let wv = self.webView, !self.isShowingStartPage else { return }
                _ = try? await wv.evaluateJavaScript("window.__qmTriggerDetect && window.__qmTriggerDetect();")
            }
        }
    }

    public func handleComicSnapshot(
        url: String,
        title: String,
        ogImage: String,
        liveImages: [DOMDetectedImage],
        html: String
    ) {
        guard !isShowingStartPage else { return }
        let blocked = SettingsStore.shared.settings.customBlockedImagePatterns

        Task.detached(priority: .userInitiated) {
            let extracted = ComicExtractor.extractChapter(
                fromHTML: html,
                url: url,
                liveImages: liveImages,
                ogImage: ogImage,
                customBlockedPatterns: blocked
            )

            // 若当前页并非漫画章节页（而是漫画详情/目录页），顺手捕获该页完整目录供阅读器秒开
            var capturedTocItems: [ComicTocItem] = []
            if extracted == nil || (extracted?.pages.count ?? 0) < 3 {
                capturedTocItems = ComicTocExtractor.extractToc(fromHTML: html, baseURL: url)
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                guard let rawChapter = extracted, rawChapter.pages.count >= 3 else {
                    if capturedTocItems.count >= 5 {
                        self.lastBrowsedTocURL = url
                        self.lastBrowsedTocHost = URL(string: url)?.host?.lowercased()
                        Task {
                            let existing = await DatabaseManager.shared.fetchToc(tocURL: url) ?? []
                            if capturedTocItems.count > existing.count {
                                await DatabaseManager.shared.saveToc(tocURL: url, items: capturedTocItems)
                            }
                        }
                    }
                    if self.detectedChapter == nil {
                        self.showComicBanner = false
                    }
                    return
                }

                // 若章节页本身未解析出目录链接，自动回填刚刚在同站浏览过的漫画详情/目录页地址
                let host = URL(string: rawChapter.url)?.host?.lowercased() ?? ""
                let resolvedTocURL: String
                if !rawChapter.tocURL.isEmpty {
                    resolvedTocURL = rawChapter.tocURL
                } else if let prevToc = self.lastBrowsedTocURL,
                          let prevHost = self.lastBrowsedTocHost,
                          !prevHost.isEmpty,
                          prevHost == host {
                    resolvedTocURL = prevToc
                } else {
                    resolvedTocURL = ""
                }

                let chapter = resolvedTocURL == rawChapter.tocURL
                    ? rawChapter
                    : ComicChapter(
                        url: rawChapter.url,
                        title: rawChapter.title,
                        comicTitle: rawChapter.comicTitle,
                        coverURL: rawChapter.coverURL,
                        pages: rawChapter.pages,
                        prevURL: rawChapter.prevURL,
                        nextURL: rawChapter.nextURL,
                        tocURL: resolvedTocURL,
                        isLocalImport: rawChapter.isLocalImport
                    )

                // 若刚识别到更多图片则刷新
                if let existing = self.detectedChapter,
                   ComicExtractor.isSameURL(existing.url, chapter.url),
                   existing.pages.count > chapter.pages.count {
                    return
                }

                self.detectedChapter = chapter
                self.showComicBanner = true

                Task {
                    let isAuto = await DatabaseManager.shared.isAutoEnterEnabled(host: host)
                    self.autoEnterThisHost = isAuto
                    let key = ComicChapter.normalizeURLKey(chapter.url) ?? chapter.url
                    let justExited = (self.recentlyExitedURLKey == key)
                        && (Date().timeIntervalSince(self.recentlyExitedTimestamp) < 8)
                    if isAuto && !justExited {
                        self.onAutoEnterComicMode?(chapter)
                    }
                }
            }
        }
    }

    public func toggleAutoEnterForCurrentHost(_ enabled: Bool) {
        guard let urlStr = detectedChapter?.url ?? (currentURLString.isEmpty ? nil : currentURLString),
              let host = URL(string: urlStr)?.host?.lowercased() else { return }
        autoEnterThisHost = enabled
        Task {
            await DatabaseManager.shared.setAutoEnter(host: host, enabled: enabled)
        }
    }

    public var isCurrentPageBookmarked: Bool {
        guard !currentURLString.isEmpty else { return false }
        return bookmarks.contains(where: { ComicExtractor.isSameURL($0.url, currentURLString) })
    }

    public func toggleBookmarkCurrentPage() {
        guard !currentURLString.isEmpty else { return }
        let url = currentURLString
        let title = pageTitle.isEmpty ? (URL(string: url)?.host ?? url) : pageTitle
        Task {
            if isCurrentPageBookmarked {
                await DatabaseManager.shared.deleteBookmark(url: url)
                showToast("已取消收藏书签")
            } else {
                await DatabaseManager.shared.saveBookmark(BookmarkItem(title: title, url: url, isQuickLink: true))
                showToast("已收藏到浏览器快捷书签")
            }
            bookmarks = await DatabaseManager.shared.fetchBookmarks()
        }
    }

    public func showToast(_ text: String) {
        statusToast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if statusToast == text {
                statusToast = nil
            }
        }
    }
}
