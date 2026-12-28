import Foundation
import SwiftUI

@MainActor
public final class BookshelfViewModel: ObservableObject {
    @Published public var comics: [ComicBookRecord] = []
    @Published public var cachedCounts: [String: Int] = [:]
    @Published public var searchText: String = ""
    @Published public var statusMessage: String?

    public var filteredComics: [ComicBookRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return comics }
        return comics.filter {
            $0.title.lowercased().contains(q)
                || $0.lastChapterTitle.lowercased().contains(q)
                || $0.sourceHost.lowercased().contains(q)
        }
    }

    public func reload() async {
        let list = await DatabaseManager.shared.fetchComics()
        var counts: [String: Int] = [:]
        for item in list {
            counts[item.id] = await DatabaseManager.shared.cachedChapterCount(comicID: item.id)
        }
        comics = list
        cachedCounts = counts
    }

    public func togglePin(_ comic: ComicBookRecord) async {
        await DatabaseManager.shared.setComicPinned(id: comic.id, pinned: !comic.isPinned)
        await reload()
    }

    public func delete(_ comic: ComicBookRecord) async {
        await DatabaseManager.shared.deleteComic(id: comic.id)
        await reload()
    }

    public func clearCache(for comic: ComicBookRecord) async {
        await DatabaseManager.shared.clearCachedChapters(comicID: comic.id)
        await reload()
        showToast("已清理「\(comic.title)」的离线缓存")
    }

    public func importLocalFiles(urls: [URL]) async {
        do {
            if let imported = try await LocalComicImporter.importFiles(urls: urls) {
                await reload()
                showToast("已导入「\(imported.title)」（\(imported.totalPagesInLastChapter) 页）")
            } else {
                showToast("所选文件中没有可导入的图片或 PDF")
            }
        } catch {
            showToast("导入失败：\(error.localizedDescription)")
        }
    }

    public func showToast(_ text: String) {
        statusMessage = text
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if statusMessage == text {
                statusMessage = nil
            }
        }
    }
}
