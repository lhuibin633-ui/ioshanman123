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

    func testKoreanEpisodePatternMatching() {
        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("12화 운명의 날"))
        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("Episode 45 - Finale"))
        XCTAssertTrue(ComicTocExtractor.looksLikeEpisodeTitle("第108话"))
        XCTAssertFalse(ComicTocExtractor.looksLikeEpisodeTitle("关于我们"))
    }
}
