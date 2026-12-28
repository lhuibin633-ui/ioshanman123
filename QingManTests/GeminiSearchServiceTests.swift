import XCTest
@testable import QingMan

final class GeminiSearchServiceTests: XCTestCase {
    func testParseGroundedResponseAndInlineLinks() throws {
        let json = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "text": "推荐《我独自升级》（나 혼자만 레벨업），可在 [WEBTOON 官方页面](https://www.webtoons.com/en/) 或 https://anilist.co/manga/105398 查看详情。"
                  }
                ]
              },
              "groundingMetadata": {
                "groundingChunks": [
                  {
                    "web": {
                      "uri": "https://www.webtoons.com/en/",
                      "title": "WEBTOON Official"
                    }
                  },
                  {
                    "web": {
                      "uri": "https://page.kakao.com/content/50866481",
                      "title": "KakaoPage Solo Leveling"
                    }
                  }
                ]
              }
            }
          ]
        }
        """

        let parsed = try GeminiSearchService.parseGenerateContentResponse(data: Data(json.utf8))
        XCTAssertTrue(parsed.text.contains("我独自升级"))
        XCTAssertEqual(parsed.sources.count, 3)
        XCTAssertEqual(parsed.sources[0].title, "WEBTOON Official")
        XCTAssertEqual(parsed.sources[1].url, "https://page.kakao.com/content/50866481")
        XCTAssertEqual(parsed.sources[2].url, "https://anilist.co/manga/105398")
    }

    func testParseErrorMessage() {
        let json = #"{"error":{"code":400,"message":"API key not valid."}}"#
        let msg = GeminiSearchService.parseErrorMessage(from: Data(json.utf8))
        XCTAssertEqual(msg, "API key not valid.")
    }
}
