import XCTest
@testable import QingMan

final class ComicExtractorTests: XCTestCase {
    func testExtractStaticLazyImagesAndNavigation() {
        let html = """
        <!doctype html>
        <html>
        <head>
          <title>我独自升级 - 第12话 暗影觉醒 - 示例漫画</title>
          <meta property="og:image" content="https://cdn.example.com/cover.jpg" />
        </head>
        <body>
          <header><img src="https://cdn.example.com/logo.png" /></header>
          <div class="comic-content">
            <img src="/static/loading.gif" data-original="https://img.example.com/ch12/001.webp" width="800" height="1600" />
            <img src="/static/loading.gif" data-src="//img.example.com/ch12/002.webp" width="800" height="1800" />
            <img srcset="https://img.example.com/ch12/003-small.jpg 400w, https://img.example.com/ch12/003-hd.jpg 1200w" width="1200" height="2200" />
            <img src="https://ads.doubleclick.net/banner.jpg" width="800" height="200" />
          </div>
          <nav class="pager">
            <a href="/comic/solo/11.html">上一话</a>
            <a href="/comic/solo/index.html">目录</a>
            <a href="/comic/solo/13.html">下一话</a>
          </nav>
        </body>
        </html>
        """

        let chapter = ComicExtractor.extractChapter(
            fromHTML: html,
            url: "https://example.com/comic/solo/12.html"
        )
        XCTAssertNotNil(chapter)
        guard let chapter else { return }

        XCTAssertEqual(chapter.comicTitle, "我独自升级")
        XCTAssertEqual(chapter.title, "第12话 暗影觉醒")
        XCTAssertEqual(chapter.coverURL, "https://cdn.example.com/cover.jpg")
        XCTAssertEqual(chapter.pages.count, 3)
        XCTAssertEqual(chapter.pages[0].url, "https://img.example.com/ch12/001.webp")
        XCTAssertEqual(chapter.pages[1].url, "https://img.example.com/ch12/002.webp")
        XCTAssertEqual(chapter.pages[2].url, "https://img.example.com/ch12/003-hd.jpg")
        XCTAssertEqual(chapter.prevURL, "https://example.com/comic/solo/11.html")
        XCTAssertEqual(chapter.tocURL, "https://example.com/comic/solo/index.html")
        XCTAssertEqual(chapter.nextURL, "https://example.com/comic/solo/13.html")
    }

    func testCustomBlockedImagePatternFiltersAds() {
        let live: [DOMDetectedImage] = [
            DOMDetectedImage(url: "https://cdn.site.com/ads/promo_end.jpg", width: 800, height: 600),
            DOMDetectedImage(url: "https://cdn.site.com/pages/p1.jpg", width: 800, height: 1800),
            DOMDetectedImage(url: "https://cdn.site.com/pages/p2.jpg", width: 800, height: 1800),
            DOMDetectedImage(url: "https://cdn.site.com/pages/p3.jpg", width: 800, height: 1800),
        ]

        let chapter = ComicExtractor.extractChapter(
            fromHTML: "<html><head><title>测试韩漫 - 第1话</title></head><body></body></html>",
            url: "https://site.com/ch/1",
            liveImages: live,
            customBlockedPatterns: ["/promo_end/"]
        )
        XCTAssertNotNil(chapter)
        XCTAssertEqual(chapter?.pages.count, 3)
        XCTAssertFalse(chapter?.pages.contains(where: { $0.url.contains("promo_end") }) ?? true)
    }

    func testPickHighestResFromSrcset() {
        let srcset = "https://cdn.test/a-320.jpg 320w, https://cdn.test/a-1440.jpg 1440w, https://cdn.test/a-720.jpg 720w"
        XCTAssertEqual(ComicExtractor.pickHighestResFromSrcset(srcset), "https://cdn.test/a-1440.jpg")
    }
}
