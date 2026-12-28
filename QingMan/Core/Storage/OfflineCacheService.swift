import Foundation
import SwiftUI

public struct OfflineCacheProgress: Equatable, Sendable {
    public let comicID: String
    public let comicTitle: String
    public var completedChapters: Int
    public var totalChapters: Int
    public var currentChapterTitle: String
    public var downloadedImages: Int
    public var totalImagesInCurrent: Int
    public var isRunning: Bool
    public var statusMessage: String
}

/// 批量离线缓存服务：下载后续 N 话章节及其全部高清原图至本地，无网环境随时畅读
@MainActor
public final class OfflineCacheService: ObservableObject {
    public static let shared = OfflineCacheService()

    @Published public var progress: OfflineCacheProgress?
    private var activeTask: Task<Void, Never>?

    private init() {}

    public func cancel() {
        activeTask?.cancel()
        activeTask = nil
        if var p = progress {
            p.isRunning = false
            p.statusMessage = "已取消离线缓存"
            progress = p
        }
    }

    public func cacheUpcomingChapters(
        comicID: String,
        comicTitle: String,
        startingChapter: ComicChapter,
        count: Int,
        customBlockedPatterns: [String]
    ) {
        activeTask?.cancel()
        let targetCount = max(1, count)
        progress = OfflineCacheProgress(
            comicID: comicID,
            comicTitle: comicTitle,
            completedChapters: 0,
            totalChapters: targetCount,
            currentChapterTitle: startingChapter.title,
            downloadedImages: 0,
            totalImagesInCurrent: startingChapter.pages.count,
            isRunning: true,
            statusMessage: "正在准备缓存…"
        )

        activeTask = Task { [weak self] in
            guard let self else { return }
            var currentChapter: ComicChapter? = startingChapter
            var completed = 0
            var visited = Set<String>()

            while completed < targetCount, let chapter = currentChapter, !Task.isCancelled {
                let norm = ComicChapter.normalizeURLKey(chapter.url) ?? chapter.url
                if visited.contains(norm) { break }
                visited.insert(norm)

                self.progress?.currentChapterTitle = chapter.title
                self.progress?.downloadedImages = 0
                self.progress?.totalImagesInCurrent = chapter.pages.count
                self.progress?.statusMessage = "正在缓存「\(chapter.title)」"

                await DatabaseManager.shared.saveCachedChapter(chapter, comicID: comicID)

                // 并发下载本话所有高清图片（每次 4 张并发）
                var imgDone = 0
                let pages = chapter.pages
                var cursor = 0
                while cursor < pages.count && !Task.isCancelled {
                    let end = min(pages.count, cursor + 4)
                    let batch = Array(pages[cursor..<end])
                    cursor = end
                    await withTaskGroup(of: Void.self) { group in
                        for page in batch {
                            group.addTask {
                                _ = await ComicImageLoader.shared.cacheOfflineImage(
                                    urlString: page.url,
                                    referer: page.referer.isEmpty ? chapter.url : page.referer
                                )
                            }
                        }
                    }
                    imgDone += batch.count
                    self.progress?.downloadedImages = imgDone
                }

                if Task.isCancelled { break }
                completed += 1
                self.progress?.completedChapters = completed

                guard completed < targetCount, !chapter.nextURL.isEmpty else { break }
                if let cachedNext = await DatabaseManager.shared.fetchCachedChapter(url: chapter.nextURL) {
                    currentChapter = cachedNext
                } else {
                    currentChapter = try? await ComicPageFetcher.shared.fetchAndExtractChapter(
                        urlString: chapter.nextURL,
                        referer: chapter.url,
                        customBlockedPatterns: customBlockedPatterns,
                        allowWebViewFallback: true
                    )
                }
            }

            if !Task.isCancelled {
                self.progress?.isRunning = false
                self.progress?.statusMessage = "已完成 \(completed) 话高清离线缓存"
            }
        }
    }
}
