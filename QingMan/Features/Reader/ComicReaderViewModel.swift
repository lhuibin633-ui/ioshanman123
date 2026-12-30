import Foundation
import SwiftUI

/// 全屏漫画阅读器启动负载
public struct ComicReaderLaunchPayload: Identifiable {
    public let id = UUID()
    public let initialChapter: ComicChapter?
    public let chapterURL: String
    public let comicID: String
    public let fallbackTitle: String
    public let fallbackTocURL: String

    public init(
        initialChapter: ComicChapter?,
        chapterURL: String,
        comicID: String,
        fallbackTitle: String,
        fallbackTocURL: String
    ) {
        self.initialChapter = initialChapter
        self.chapterURL = chapterURL
        self.comicID = comicID
        self.fallbackTitle = fallbackTitle
        self.fallbackTocURL = fallbackTocURL
    }
}

@MainActor
public final class ComicReaderViewModel: ObservableObject {
    @Published public var currentChapter: ComicChapter?
    @Published public var isLoadingChapter: Bool = false
    @Published public var errorMessage: String?

    @Published public var currentPageIndex: Int = 0
    @Published public var restoredPageIndex: Int? = nil
    @Published public var scrollToPageRequest: (id: UUID, index: Int)? = nil

    @Published public var showHUD: Bool = false
    @Published public var isAutoScrolling: Bool = false
    @Published public var isInBookshelf: Bool = false
    @Published public var statusToast: String?

    @Published public var tocItems: [ComicTocItem] = []
    @Published public var isLoadingToc: Bool = false
    @Published public var cachedChapterURLs: Set<String> = []

    public let comicID: String
    public var fallbackTitle: String
    public var fallbackTocURL: String

    private var preloadTask: Task<Void, Never>?
    private var progressSaveTask: Task<Void, Never>?
    private var preloadedChapters: [String: ComicChapter] = [:]

    public init(payload: ComicReaderLaunchPayload) {
        self.comicID = payload.comicID
        self.fallbackTitle = payload.fallbackTitle
        self.fallbackTocURL = payload.fallbackTocURL
        self.currentChapter = payload.initialChapter
    }

    public func bootstrap(payload: ComicReaderLaunchPayload, settings: ComicReaderSettings) async {
        isInBookshelf = (await DatabaseManager.shared.fetchComic(id: comicID)) != nil
        cachedChapterURLs = await DatabaseManager.shared.cachedChapterURLs(comicID: comicID)

        if let initial = payload.initialChapter {
            await activateChapter(initial, settings: settings, restoreSavedProgress: true)
        } else {
            await loadChapter(url: payload.chapterURL, referer: nil, settings: settings, restoreSavedProgress: true)
        }
    }

    public func loadChapter(
        url: String,
        referer: String?,
        settings: ComicReaderSettings,
        restoreSavedProgress: Bool = false
    ) async {
        guard !url.isEmpty else { return }
        isLoadingChapter = true
        errorMessage = nil
        isAutoScrolling = false

        let key = ComicChapter.normalizeURLKey(url) ?? url

        // 1. 内存预加载命中
        if let mem = preloadedChapters[key] {
            isLoadingChapter = false
            await activateChapter(mem, settings: settings, restoreSavedProgress: restoreSavedProgress)
            return
        }

        // 2. SQLite 离线缓存命中
        if let cached = await DatabaseManager.shared.fetchCachedChapter(url: url), !cached.pages.isEmpty {
            isLoadingChapter = false
            await activateChapter(cached, settings: settings, restoreSavedProgress: restoreSavedProgress)
            return
        }

        // 3. 网络双通道抓取（URLSession -> 离屏 WKWebView 回退）
        do {
            let fetched = try await ComicPageFetcher.shared.fetchAndExtractChapter(
                urlString: url,
                referer: referer,
                customBlockedPatterns: settings.customBlockedImagePatterns,
                allowWebViewFallback: true
            )
            isLoadingChapter = false
            await activateChapter(fetched, settings: settings, restoreSavedProgress: restoreSavedProgress)
        } catch {
            isLoadingChapter = false
            errorMessage = error.localizedDescription
        }
    }

    private func activateChapter(_ chapter: ComicChapter, settings: ComicReaderSettings, restoreSavedProgress: Bool) async {
        currentChapter = chapter
        currentPageIndex = 0
        restoredPageIndex = nil

        if !chapter.tocURL.isEmpty {
            fallbackTocURL = chapter.tocURL
        }
        if !chapter.comicTitle.isEmpty {
            fallbackTitle = chapter.comicTitle
        }

        // 自动缓存章节元数据并更新书架
        await DatabaseManager.shared.saveCachedChapter(chapter, comicID: comicID)
        cachedChapterURLs.insert(ComicChapter.normalizeURLKey(chapter.url) ?? chapter.url)

        if restoreSavedProgress,
           let saved = await DatabaseManager.shared.fetchProgress(chapterURL: chapter.url) {
            let clamped = max(0, min(saved.pageIndex, max(0, chapter.pages.count - 1)))
            currentPageIndex = clamped
            restoredPageIndex = clamped
            if clamped > 0 {
                scrollToPageRequest = (UUID(), clamped)
            }
        }

        await upsertBookshelfRecord(chapter: chapter, pageIndex: currentPageIndex)
        isInBookshelf = true

        // 预加载当前话前 6 张高清图
        ComicImageLoader.shared.prefetch(pages: chapter.pages, from: currentPageIndex, count: 6)

        // 后台静默预加载下一话
        if settings.preloadAheadChapters > 0 && !chapter.nextURL.isEmpty {
            scheduleNextChapterPreload(nextURL: chapter.nextURL, referer: chapter.url, settings: settings)
        }
    }

    private func scheduleNextChapterPreload(nextURL: String, referer: String, settings: ComicReaderSettings) {
        preloadTask?.cancel()
        preloadTask = Task { [weak self] in
            guard let self else { return }
            let key = ComicChapter.normalizeURLKey(nextURL) ?? nextURL
            if self.preloadedChapters[key] != nil { return }
            if let cached = await DatabaseManager.shared.fetchCachedChapter(url: nextURL) {
                self.preloadedChapters[key] = cached
                ComicImageLoader.shared.prefetch(pages: cached.pages, from: 0, count: 4)
                return
            }
            guard let fetched = try? await ComicPageFetcher.shared.fetchAndExtractChapter(
                urlString: nextURL,
                referer: referer,
                customBlockedPatterns: settings.customBlockedImagePatterns,
                allowWebViewFallback: true
            ) else { return }
            guard !Task.isCancelled else { return }
            self.preloadedChapters[key] = fetched
            await DatabaseManager.shared.saveCachedChapter(fetched, comicID: self.comicID)
            self.cachedChapterURLs.insert(key)
            ComicImageLoader.shared.prefetch(pages: fetched.pages, from: 0, count: 4)
        }
    }

    public func updateVisiblePageIndex(_ index: Int, scrollOffsetY: Double = 0) {
        guard let chapter = currentChapter else { return }
        let clamped = max(0, min(index, max(0, chapter.pages.count - 1)))
        if currentPageIndex != clamped {
            currentPageIndex = clamped
            ComicImageLoader.shared.prefetch(pages: chapter.pages, from: clamped + 1, count: 5)
        }

        progressSaveTask?.cancel()
        progressSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self, let active = self.currentChapter else { return }
            await DatabaseManager.shared.saveProgress(ComicProgressRecord(
                chapterURL: active.url,
                comicID: self.comicID,
                pageIndex: clamped,
                scrollOffsetY: scrollOffsetY
            ))
            await self.upsertBookshelfRecord(chapter: active, pageIndex: clamped)
        }
    }

    public func jumpToPage(_ index: Int) {
        guard let chapter = currentChapter, !chapter.pages.isEmpty else { return }
        let clamped = max(0, min(index, chapter.pages.count - 1))
        currentPageIndex = clamped
        scrollToPageRequest = (UUID(), clamped)
        ComicImageLoader.shared.prefetch(pages: chapter.pages, from: clamped, count: 5)
    }

    public func goToNextChapter(settings: ComicReaderSettings) async {
        guard let chapter = currentChapter else { return }
        if !chapter.nextURL.isEmpty {
            await loadChapter(url: chapter.nextURL, referer: chapter.url, settings: settings)
            return
        }
        // 尝试从目录定位下一话
        if let idx = tocItems.firstIndex(where: { ComicExtractor.isSameURL($0.url, chapter.url) }),
           idx + 1 < tocItems.count {
            await loadChapter(url: tocItems[idx + 1].url, referer: chapter.url, settings: settings)
            return
        }
        showToast("已经是最新一话了")
    }

    public func goToPreviousChapter(settings: ComicReaderSettings) async {
        guard let chapter = currentChapter else { return }
        if !chapter.prevURL.isEmpty {
            await loadChapter(url: chapter.prevURL, referer: chapter.url, settings: settings)
            return
        }
        if let idx = tocItems.firstIndex(where: { ComicExtractor.isSameURL($0.url, chapter.url) }),
           idx > 0 {
            await loadChapter(url: tocItems[idx - 1].url, referer: chapter.url, settings: settings)
            return
        }
        showToast("已经是第一话了")
    }

    public func loadTocIfNeeded(forceRefresh: Bool = false) async {
        let tocURL = currentChapter?.tocURL.isEmpty == false ? currentChapter!.tocURL : fallbackTocURL
        let currentURL = currentChapter?.url ?? ""
        guard !tocURL.isEmpty || !currentURL.isEmpty else { return }

        var cachedItems: [ComicTocItem] = []
        if !forceRefresh, !tocURL.isEmpty,
           let cached = await DatabaseManager.shared.fetchToc(tocURL: tocURL),
           !cached.isEmpty {
            cachedItems = cached
            tocItems = cached

            // 若缓存目录已包含当前阅读话且话数足够完整（>= 30），直接秒开；否则继续后台补全展开
            let containsCurrent = currentURL.isEmpty
                || cached.contains(where: { ComicExtractor.isSameURL($0.url, currentURL) })
            if containsCurrent && cached.count >= 30 {
                return
            }
        }

        isLoadingToc = true
        if let fetched = try? await ComicPageFetcher.shared.fetchToc(
            urlString: tocURL,
            currentChapterURL: currentURL.isEmpty ? nil : currentURL
        ), !fetched.isEmpty {
            let finalItems = forceRefresh
                ? fetched
                : ComicTocExtractor.mergeBestCandidates(cachedItems, fetched)
            tocItems = finalItems
            if !tocURL.isEmpty {
                await DatabaseManager.shared.saveToc(tocURL: tocURL, items: finalItems)
            }
        }
        isLoadingToc = false
    }

    public func toggleBookshelf() async {
        guard let chapter = currentChapter else { return }
        if isInBookshelf {
            await DatabaseManager.shared.deleteComic(id: comicID)
            isInBookshelf = false
            showToast("已从书架移除")
        } else {
            await upsertBookshelfRecord(chapter: chapter, pageIndex: currentPageIndex)
            isInBookshelf = true
            showToast("已加入书架")
        }
    }

    private func upsertBookshelfRecord(chapter: ComicChapter, pageIndex: Int) async {
        let existing = await DatabaseManager.shared.fetchComic(id: comicID)
        let host = chapter.isLocalImport ? "本地导入" : (URL(string: chapter.url)?.host ?? "")
        let cover = existing?.coverURL.isEmpty == false ? existing!.coverURL : chapter.coverURL
        let record = ComicBookRecord(
            id: comicID,
            title: chapter.comicTitle.isEmpty ? fallbackTitle : chapter.comicTitle,
            sourceHost: host,
            coverURL: cover,
            coverReferer: chapter.url,
            tocURL: chapter.tocURL.isEmpty ? fallbackTocURL : chapter.tocURL,
            lastChapterURL: chapter.url,
            lastChapterTitle: chapter.title,
            lastPageIndex: pageIndex,
            totalPagesInLastChapter: chapter.pages.count,
            isPinned: existing?.isPinned ?? false,
            isLocal: chapter.isLocalImport,
            updatedAt: Date(),
            createdAt: existing?.createdAt ?? Date()
        )
        await DatabaseManager.shared.upsertComic(record)
    }

    public func showToast(_ text: String) {
        statusToast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if statusToast == text {
                statusToast = nil
            }
        }
    }
}
