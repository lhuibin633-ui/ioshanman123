import Foundation
import SQLite3

/// 基于系统原生 SQLite3（WAL 模式）的线程安全持久化存储，全面兼容 iOS 16+
public actor DatabaseManager {
    public static let shared = DatabaseManager()

    private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private var db: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(databaseURL: URL? = nil) {
        let targetURL = databaseURL ?? Self.defaultDatabaseURL()
        do {
            let folder = targetURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var handle: OpaquePointer?
            let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
            if sqlite3_open_v2(targetURL.path, &handle, flags, nil) == SQLITE_OK {
                self.db = handle
                Self.bootstrap(db: handle)
            } else if let handle {
                sqlite3_close(handle)
            }
        } catch {
            self.db = nil
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private static func defaultDatabaseURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("QingMan", isDirectory: true)
            .appendingPathComponent("qingman.sqlite")
    }

    private static func bootstrap(db: OpaquePointer?) {
        let sql = """
        PRAGMA journal_mode = WAL;
        PRAGMA foreign_keys = ON;
        PRAGMA busy_timeout = 5000;

        CREATE TABLE IF NOT EXISTS comics (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            source_host TEXT NOT NULL,
            cover_url TEXT NOT NULL,
            cover_referer TEXT NOT NULL DEFAULT '',
            toc_url TEXT NOT NULL,
            last_chapter_url TEXT NOT NULL,
            last_chapter_title TEXT NOT NULL,
            last_page_index INTEGER NOT NULL DEFAULT 0,
            total_pages INTEGER NOT NULL DEFAULT 0,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            is_local INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS chapter_progress (
            chapter_url TEXT PRIMARY KEY,
            comic_id TEXT NOT NULL,
            page_index INTEGER NOT NULL DEFAULT 0,
            scroll_offset_y REAL NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS cached_chapters (
            url TEXT PRIMARY KEY,
            comic_id TEXT NOT NULL,
            title TEXT NOT NULL,
            comic_title TEXT NOT NULL,
            cover_url TEXT NOT NULL DEFAULT '',
            pages_json TEXT NOT NULL,
            prev_url TEXT NOT NULL,
            next_url TEXT NOT NULL,
            toc_url TEXT NOT NULL,
            is_local INTEGER NOT NULL DEFAULT 0,
            cached_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_cached_chapters_comic ON cached_chapters(comic_id);

        CREATE TABLE IF NOT EXISTS toc_cache (
            toc_url TEXT PRIMARY KEY,
            items_json TEXT NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS bookmarks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            url TEXT NOT NULL UNIQUE,
            is_quick_link INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS browsing_history (
            url TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            visited_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS auto_enter_hosts (
            host TEXT PRIMARY KEY,
            enabled INTEGER NOT NULL DEFAULT 1
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        value.withCString { ptr in
            sqlite3_bind_text(stmt, index, ptr, -1, sqliteTransient)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    // MARK: - Comics Bookshelf

    public func upsertComic(_ comic: ComicBookRecord) {
        guard let db else { return }
        let sql = """
        INSERT INTO comics (
            id, title, source_host, cover_url, cover_referer, toc_url,
            last_chapter_url, last_chapter_title, last_page_index, total_pages,
            is_pinned, is_local, updated_at, created_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = CASE WHEN excluded.title != '' THEN excluded.title ELSE comics.title END,
            source_host = CASE WHEN excluded.source_host != '' THEN excluded.source_host ELSE comics.source_host END,
            cover_url = CASE WHEN excluded.cover_url != '' THEN excluded.cover_url ELSE comics.cover_url END,
            cover_referer = CASE WHEN excluded.cover_referer != '' THEN excluded.cover_referer ELSE comics.cover_referer END,
            toc_url = CASE WHEN excluded.toc_url != '' THEN excluded.toc_url ELSE comics.toc_url END,
            last_chapter_url = excluded.last_chapter_url,
            last_chapter_title = excluded.last_chapter_title,
            last_page_index = excluded.last_page_index,
            total_pages = CASE WHEN excluded.total_pages > 0 THEN excluded.total_pages ELSE comics.total_pages END,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: comic.id)
        bindText(stmt, index: 2, value: comic.title)
        bindText(stmt, index: 3, value: comic.sourceHost)
        bindText(stmt, index: 4, value: comic.coverURL)
        bindText(stmt, index: 5, value: comic.coverReferer)
        bindText(stmt, index: 6, value: comic.tocURL)
        bindText(stmt, index: 7, value: comic.lastChapterURL)
        bindText(stmt, index: 8, value: comic.lastChapterTitle)
        sqlite3_bind_int(stmt, 9, Int32(comic.lastPageIndex))
        sqlite3_bind_int(stmt, 10, Int32(comic.totalPagesInLastChapter))
        sqlite3_bind_int(stmt, 11, comic.isPinned ? 1 : 0)
        sqlite3_bind_int(stmt, 12, comic.isLocal ? 1 : 0)
        sqlite3_bind_double(stmt, 13, comic.updatedAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 14, comic.createdAt.timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func fetchComics() -> [ComicBookRecord] {
        guard let db else { return [] }
        let sql = """
        SELECT id, title, source_host, cover_url, cover_referer, toc_url,
               last_chapter_url, last_chapter_title, last_page_index, total_pages,
               is_pinned, is_local, updated_at, created_at
        FROM comics
        ORDER BY is_pinned DESC, updated_at DESC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var result: [ComicBookRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(ComicBookRecord(
                id: columnText(stmt, index: 0),
                title: columnText(stmt, index: 1),
                sourceHost: columnText(stmt, index: 2),
                coverURL: columnText(stmt, index: 3),
                coverReferer: columnText(stmt, index: 4),
                tocURL: columnText(stmt, index: 5),
                lastChapterURL: columnText(stmt, index: 6),
                lastChapterTitle: columnText(stmt, index: 7),
                lastPageIndex: Int(sqlite3_column_int(stmt, 8)),
                totalPagesInLastChapter: Int(sqlite3_column_int(stmt, 9)),
                isPinned: sqlite3_column_int(stmt, 10) != 0,
                isLocal: sqlite3_column_int(stmt, 11) != 0,
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 12)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 13))
            ))
        }
        return result
    }

    public func fetchComic(id: String) -> ComicBookRecord? {
        fetchComics().first(where: { $0.id == id })
    }

    public func setComicPinned(id: String, pinned: Bool) {
        guard let db else { return }
        let sql = "UPDATE comics SET is_pinned = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, pinned ? 1 : 0)
        bindText(stmt, index: 2, value: id)
        sqlite3_step(stmt)
    }

    public func deleteComic(id: String) {
        guard let db else { return }
        let tables = [
            "DELETE FROM comics WHERE id = ?;",
            "DELETE FROM chapter_progress WHERE comic_id = ?;",
            "DELETE FROM cached_chapters WHERE comic_id = ?;",
        ]
        for sql in tables {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, index: 1, value: id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    // MARK: - Progress

    public func saveProgress(_ progress: ComicProgressRecord) {
        guard let db else { return }
        let key = ComicChapter.normalizeURLKey(progress.chapterURL) ?? progress.chapterURL
        let sql = """
        INSERT INTO chapter_progress (chapter_url, comic_id, page_index, scroll_offset_y, updated_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(chapter_url) DO UPDATE SET
            comic_id = excluded.comic_id,
            page_index = excluded.page_index,
            scroll_offset_y = excluded.scroll_offset_y,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: progress.comicID)
        sqlite3_bind_int(stmt, 3, Int32(progress.pageIndex))
        sqlite3_bind_double(stmt, 4, progress.scrollOffsetY)
        sqlite3_bind_double(stmt, 5, progress.updatedAt.timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func fetchProgress(chapterURL: String) -> ComicProgressRecord? {
        guard let db else { return nil }
        let key = ComicChapter.normalizeURLKey(chapterURL) ?? chapterURL
        let sql = "SELECT chapter_url, comic_id, page_index, scroll_offset_y, updated_at FROM chapter_progress WHERE chapter_url = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return ComicProgressRecord(
            chapterURL: columnText(stmt, index: 0),
            comicID: columnText(stmt, index: 1),
            pageIndex: Int(sqlite3_column_int(stmt, 2)),
            scrollOffsetY: sqlite3_column_double(stmt, 3),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        )
    }

    // MARK: - Cached Chapters

    public func saveCachedChapter(_ chapter: ComicChapter, comicID: String) {
        guard let db else { return }
        let key = ComicChapter.normalizeURLKey(chapter.url) ?? chapter.url
        guard let pagesData = try? encoder.encode(chapter.pages),
              let pagesJSON = String(data: pagesData, encoding: .utf8) else { return }

        let sql = """
        INSERT INTO cached_chapters (
            url, comic_id, title, comic_title, cover_url, pages_json,
            prev_url, next_url, toc_url, is_local, cached_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET
            comic_id = excluded.comic_id,
            title = excluded.title,
            comic_title = excluded.comic_title,
            cover_url = excluded.cover_url,
            pages_json = excluded.pages_json,
            prev_url = excluded.prev_url,
            next_url = excluded.next_url,
            toc_url = excluded.toc_url,
            is_local = excluded.is_local,
            cached_at = excluded.cached_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: comicID)
        bindText(stmt, index: 3, value: chapter.title)
        bindText(stmt, index: 4, value: chapter.comicTitle)
        bindText(stmt, index: 5, value: chapter.coverURL)
        bindText(stmt, index: 6, value: pagesJSON)
        bindText(stmt, index: 7, value: chapter.prevURL)
        bindText(stmt, index: 8, value: chapter.nextURL)
        bindText(stmt, index: 9, value: chapter.tocURL)
        sqlite3_bind_int(stmt, 10, chapter.isLocalImport ? 1 : 0)
        sqlite3_bind_double(stmt, 11, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func fetchCachedChapter(url: String) -> ComicChapter? {
        guard let db else { return nil }
        let key = ComicChapter.normalizeURLKey(url) ?? url
        let sql = """
        SELECT url, title, comic_title, cover_url, pages_json, prev_url, next_url, toc_url, is_local
        FROM cached_chapters WHERE url = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let pagesJSON = columnText(stmt, index: 4)
        let pages = (try? decoder.decode([ComicPageImage].self, from: Data(pagesJSON.utf8))) ?? []
        return ComicChapter(
            url: columnText(stmt, index: 0),
            title: columnText(stmt, index: 1),
            comicTitle: columnText(stmt, index: 2),
            coverURL: columnText(stmt, index: 3),
            pages: pages,
            prevURL: columnText(stmt, index: 5),
            nextURL: columnText(stmt, index: 6),
            tocURL: columnText(stmt, index: 7),
            isLocalImport: sqlite3_column_int(stmt, 8) != 0
        )
    }

    public func cachedChapterCount(comicID: String) -> Int {
        guard let db else { return 0 }
        let sql = "SELECT COUNT(*) FROM cached_chapters WHERE comic_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: comicID)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    public func cachedChapterURLs(comicID: String) -> Set<String> {
        guard let db else { return [] }
        let sql = "SELECT url FROM cached_chapters WHERE comic_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: comicID)
        var out = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.insert(columnText(stmt, index: 0))
        }
        return out
    }

    public func clearCachedChapters(comicID: String) {
        guard let db else { return }
        let sql = "DELETE FROM cached_chapters WHERE comic_id = ? AND is_local = 0;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: comicID)
        sqlite3_step(stmt)
    }

    // MARK: - TOC Cache

    public func saveToc(tocURL: String, items: [ComicTocItem]) {
        guard let db else { return }
        let key = ComicChapter.normalizeURLKey(tocURL) ?? tocURL
        guard let data = try? encoder.encode(items),
              let json = String(data: data, encoding: .utf8) else { return }
        let sql = """
        INSERT INTO toc_cache (toc_url, items_json, updated_at)
        VALUES (?, ?, ?)
        ON CONFLICT(toc_url) DO UPDATE SET
            items_json = excluded.items_json,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: json)
        sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func fetchToc(tocURL: String) -> [ComicTocItem]? {
        guard let db else { return nil }
        let key = ComicChapter.normalizeURLKey(tocURL) ?? tocURL
        let sql = "SELECT items_json FROM toc_cache WHERE toc_url = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let json = columnText(stmt, index: 0)
        return try? decoder.decode([ComicTocItem].self, from: Data(json.utf8))
    }

    // MARK: - Bookmarks & History

    public func saveBookmark(_ item: BookmarkItem) {
        guard let db else { return }
        let sql = """
        INSERT INTO bookmarks (id, title, url, is_quick_link, created_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET
            title = excluded.title,
            is_quick_link = excluded.is_quick_link;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: item.id)
        bindText(stmt, index: 2, value: item.title)
        bindText(stmt, index: 3, value: item.url)
        sqlite3_bind_int(stmt, 4, item.isQuickLink ? 1 : 0)
        sqlite3_bind_double(stmt, 5, item.createdAt.timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func fetchBookmarks() -> [BookmarkItem] {
        guard let db else { return [] }
        let sql = "SELECT id, title, url, is_quick_link, created_at FROM bookmarks ORDER BY is_quick_link DESC, created_at DESC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var result: [BookmarkItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(BookmarkItem(
                id: columnText(stmt, index: 0),
                title: columnText(stmt, index: 1),
                url: columnText(stmt, index: 2),
                isQuickLink: sqlite3_column_int(stmt, 3) != 0,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            ))
        }
        return result
    }

    public func deleteBookmark(url: String) {
        guard let db else { return }
        let sql = "DELETE FROM bookmarks WHERE url = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: url)
        sqlite3_step(stmt)
    }

    public func recordHistory(url: String, title: String) {
        guard let db, !url.isEmpty, url != "about:blank" else { return }
        let sql = """
        INSERT INTO browsing_history (url, title, visited_at)
        VALUES (?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET
            title = CASE WHEN excluded.title != '' THEN excluded.title ELSE browsing_history.title END,
            visited_at = excluded.visited_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: url)
        bindText(stmt, index: 2, value: title.isEmpty ? url : title)
        sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
        sqlite3_step(stmt)

        // 保留最近 200 条历史
        sqlite3_exec(
            db,
            "DELETE FROM browsing_history WHERE url NOT IN (SELECT url FROM browsing_history ORDER BY visited_at DESC LIMIT 200);",
            nil, nil, nil
        )
    }

    public func fetchHistory(limit: Int = 80) -> [BrowsingHistoryItem] {
        guard let db else { return [] }
        let sql = "SELECT url, title, visited_at FROM browsing_history ORDER BY visited_at DESC LIMIT ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var result: [BrowsingHistoryItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(BrowsingHistoryItem(
                url: columnText(stmt, index: 0),
                title: columnText(stmt, index: 1),
                visitedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            ))
        }
        return result
    }

    public func clearHistory() {
        guard let db else { return }
        sqlite3_exec(db, "DELETE FROM browsing_history;", nil, nil, nil)
    }

    // MARK: - Auto Enter Comic Mode Hosts

    public func setAutoEnter(host: String, enabled: Bool) {
        guard let db else { return }
        let clean = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if enabled {
            let sql = "INSERT INTO auto_enter_hosts (host, enabled) VALUES (?, 1) ON CONFLICT(host) DO UPDATE SET enabled = 1;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, index: 1, value: clean)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        } else {
            let sql = "DELETE FROM auto_enter_hosts WHERE host = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, index: 1, value: clean)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func isAutoEnterEnabled(host: String) -> Bool {
        guard let db else { return false }
        let clean = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        let sql = "SELECT enabled FROM auto_enter_hosts WHERE host = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: clean)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
        return sqlite3_column_int(stmt, 0) != 0
    }
}
