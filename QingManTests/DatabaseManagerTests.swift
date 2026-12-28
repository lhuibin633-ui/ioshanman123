import XCTest
@testable import QingMan

final class DatabaseManagerTests: XCTestCase {
    func testBookshelfProgressAndCachedChaptersCRUD() async {
        let tempDB = FileManager.default.temporaryDirectory
            .appendingPathComponent("qingman_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempDB) }

        let db = DatabaseManager(databaseURL: tempDB)

        let record = ComicBookRecord(
            id: "comic_001",
            title: "全知读者视角",
            sourceHost: "example.com",
            coverURL: "https://example.com/cover.jpg",
            tocURL: "https://example.com/toc",
            lastChapterURL: "https://example.com/ch/10",
            lastChapterTitle: "第10话",
            lastPageIndex: 8,
            totalPagesInLastChapter: 42
        )
        await db.upsertComic(record)

        let comics = await db.fetchComics()
        XCTAssertEqual(comics.count, 1)
        XCTAssertEqual(comics.first?.title, "全知读者视角")

        await db.setComicPinned(id: "comic_001", pinned: true)
        let pinned = await db.fetchComic(id: "comic_001")
        XCTAssertEqual(pinned?.isPinned, true)

        let progress = ComicProgressRecord(
            chapterURL: "https://example.com/ch/10",
            comicID: "comic_001",
            pageIndex: 15,
            scrollOffsetY: 3200.5
        )
        await db.saveProgress(progress)
        let loadedProgress = await db.fetchProgress(chapterURL: "https://example.com/ch/10")
        XCTAssertEqual(loadedProgress?.pageIndex, 15)

        let chapter = ComicChapter(
            url: "https://example.com/ch/10",
            title: "第10话",
            comicTitle: "全知读者视角",
            pages: [
                ComicPageImage(index: 0, url: "https://example.com/img/1.jpg", width: 800, height: 1600),
                ComicPageImage(index: 1, url: "https://example.com/img/2.jpg", width: 800, height: 1600),
            ],
            prevURL: "https://example.com/ch/9",
            nextURL: "https://example.com/ch/11"
        )
        await db.saveCachedChapter(chapter, comicID: "comic_001")

        let loadedChapter = await db.fetchCachedChapter(url: "https://example.com/ch/10")
        XCTAssertEqual(loadedChapter?.pages.count, 2)
        let count = await db.cachedChapterCount(comicID: "comic_001")
        XCTAssertEqual(count, 1)

        await db.setAutoEnter(host: "example.com", enabled: true)
        let isAuto = await db.isAutoEnterEnabled(host: "example.com")
        XCTAssertTrue(isAuto)

        await db.deleteComic(id: "comic_001")
        let afterDelete = await db.fetchComics()
        XCTAssertTrue(afterDelete.isEmpty)
    }
}
