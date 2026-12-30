import XCTest
@testable import QingMan

final class ComicTocExtractorTests: XCTestCase {
    func testExtractAndNormalizeReversedKoreanChineseToc() {
        let html = """
        <!doctype html>
        <html>
        <body>
          <ul class="chapter-list">
            <li><a href="/book/1/ep3">第3话 决战</a></li>
            <li><a href="/book/1/ep2">第2话 试炼</a></li>
            <li><a href="/book/1/ep1">第1话 觉醒</a></li>
            <li><a href="https://ads.otherdomain.com/click">广告跳转</a></li>
          </ul>
        </body>
        </html>
        """

        let items = ComicTocExtractor.extractToc(fromHTML: html, baseURL: "https://manhwa.example.com/book/1")
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].title, "第1话 觉醒")
        XCTAssertEqual(items[1].title, "第2话 试炼")
        XCTAssertEqual(items[2].title, "第3话 决战")
        XCTAssertEqual(items[0].url, "https://manhwa.example.com/book/1/ep1")
    }

    func testMergeMultipleVolumeContainersAndWpMangaItems() {
        let html = """
        <!doctype html>
        <html>
        <body>
          <ul class="chapter-list">
            <li><a href="/m/99/c1">第1话</a></li>
            <li><a href="/m/99/c2">第2话</a></li>
          </ul>
          <ul class="chapter-list">
            <li><a href="/m/99/c3">第3话</a></li>
            <li><a href="/m/99/c4">第4话</a></li>
            <li><a href="/m/99/extra1">番外1 特别篇</a></li>
          </ul>
        </body>
        </html>
        """

        let items = ComicTocExtractor.extractToc(fromHTML: html, baseURL: "https://manhwa.example.com/m/99")
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items.first?.title, "第1话")
        XCTAssertEqual(items.last?.title, "番外1 特别篇")

        let wpHTML = """
        <html><body>
          <li class="wp-manga-chapter"><a href="/manga/solo/ch-3/">Chapter 3</a></li>
          <li class="wp-manga-chapter"><a href="/manga/solo/ch-2/">Chapter 2</a></li>
          <li class="wp-manga-chapter"><a href="/manga/solo/ch-1/">Chapter 1</a></li>
        </body></html>
        """
        let wpItems = ComicTocExtractor.extractToc(fromHTML: wpHTML, baseURL: "https://manhwa.example.com/manga/solo/")
        XCTAssertEqual(wpItems.count, 3)
        XCTAssertEqual(wpItems[0].title, "Chapter 1")
        XCTAssertEqual(wpItems[2].title, "Chapter 3")
    }

    func testAnalyzePaginationFullTocAndExpandControl() {
        let html = """
        <!doctype html>
        <html>
        <body>
          <div class="chapter-list">
            <a href="/book/2/ch1">第1话</a>
            <a href="/book/2/ch2">第2话</a>
            <a href="/book/2/ch3">第3话</a>
          </div>
          <a href="/book/2/all">查看全部章节</a>
          <div class="pagination">
            <a href="/book/2?page=1">1</a>
            <a href="/book/2?page=2">2</a>
            <a href="/book/2?page=3">3</a>
            <a href="/book/2?page=2">下一页</a>
          </div>
          <button onclick="loadMore()">展开全部</button>
        </body>
        </html>
        """

        let analysis = ComicTocExtractor.analyzeTocPage(fromHTML: html, baseURL: "https://manhwa.example.com/book/2?page=1")
        XCTAssertEqual(analysis.items.count, 3)
        XCTAssertEqual(analysis.fullTocURL, "https://manhwa.example.com/book/2/all")
        XCTAssertEqual(analysis.paginatedURLs.count, 3)
        XCTAssertEqual(analysis.nextPageURL, "https://manhwa.example.com/book/2?page=2")
        XCTAssertTrue(analysis.hasExpandControl)
    }

    func testMergePaginatedTocStripsRepeatedLatestHeader() {
        let latest = ComicTocItem(title: "第50话 最终章", url: "https://m.test/b/50", index: 0)
        let page1 = [
            latest,
            ComicTocItem(title: "第1话", url: "https://m.test/b/1", index: 1),
            ComicTocItem(title: "第2话", url: "https://m.test/b/2", index: 2),
        ]
        let page2 = [
            latest,
            ComicTocItem(title: "第3话", url: "https://m.test/b/3", index: 1),
            ComicTocItem(title: "第4话", url: "https://m.test/b/4", index: 2),
        ]

        let merged = ComicTocExtractor.mergePaginatedTocPages([page1, page2])
        XCTAssertEqual(merged.count, 5)
        XCTAssertEqual(merged[0].title, "第1话")
        XCTAssertEqual(merged[3].title, "第4话")
        XCTAssertEqual(merged[4].title, "第50话 最终章")
    }

    func testChapterSelectAndKoreanEpisodePatternMatching() {
        let html = """
        <html><body>
          <select name="chapter-select">
            <option value="/read/1">第1话</option>
            <option value="/read/2">第2话</option>
            <option value="/read/3">第3话</option>
            <option value="/read/4">第4话</option>
            <option value="/read/5">第5话</option>
          </select>
        </body></html>
        """
        let items = ComicTocExtractor.extractToc(fromHTML: html, baseURL: "https://m.test/read/3")
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items.first?.url, "https://m.test/read/1")

        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("12화 운명의 날"))
        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("Episode 45 - Finale"))
        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("第108话"))
        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("番外1 婚后生活"))
        XCTAssertFalse(ComicTocExtractor.looksLikeEpisodeTitle("关于我们"))
    }
}
