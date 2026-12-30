import Foundation
import SwiftSoup

/// 漫画页面智能提取器（结合浏览器实时 DOM 识别 + SwiftSoup HTML 静态提取）
public enum ComicExtractor {
    private static let lazyAttributes = [
        "data-original",
        "data-src",
        "data-lazy-src",
        "data-lazy",
        "data-url",
        "data-img",
        "data-image",
        "data-echo",
        "data-actualsrc",
        "data-high-res-src",
        "file",
    ]

    private static let noiseURLPatterns: [String] = [
        "logo", "icon", "favicon", "avatar", "badge", "emoji", "smiley",
        "loading", "spinner", "placeholder", "blank.gif", "spacer", "1x1",
        "doubleclick", "googlesyndication", "adserver", "popads", "exoclick",
        "qrcode", "qr_code", "appstore", "googleplay", "download_btn",
    ]

    private static let comicContainerSelectors: [String] = [
        "#comic-content", "#chapter-content", "#readerarea", ".reading-content",
        ".chapter-content", ".comic-content", ".comic-list", ".comic-images",
        ".viewer_img", ".viewer-img", ".viewer_lst", ".webtoon-viewer",
        ".page-break", ".manga-pages", ".chapter_img", ".img-content",
        "#images", "#image-list", ".pic_list", ".toon-view", "article", "main",
    ]

    private static let noiseContainerSelectors: [String] = [
        "header", "footer", "nav", "aside", ".sidebar", ".comments", "#comments",
        ".recommend", ".related", ".advertisement", ".ads", ".banner", ".popup",
    ]

    private static let nextKeywords = [
        "下一话", "下一話", "下一章", "下章", "下话", "next chapter", "next episode",
        "next ep", "다음화", "다음 화", "次話", "次の話", "next",
    ]

    private static let prevKeywords = [
        "上一话", "上一話", "上一章", "上章", "上话", "prev chapter", "previous chapter",
        "prev episode", "previous episode", "이전화", "이전 화", "前話", "前の話", "prev", "previous",
    ]

    private static let tocKeywords = [
        "目录", "目錄", "章节列表", "章節列表", "话数列表", "全部章节", "全部章節",
        "全部话数", "全部話數", "返回目录", "回目录", "返回详情", "漫画详情", "漫畫詳情",
        "作品详情", "选集", "選集", "chapters", "chapter list", "all chapters",
        "episodes", "episode list", "back to manga", "목록", "목차", "회차", "회차목록",
        "전체보기", "一覧", "contents",
    ]

    /// 综合解析漫画章节（当来自浏览器实时快照时，优先使用 liveImages 保留 JS 渲染与高清尺寸信息）
    public static func extractChapter(
        fromHTML html: String,
        url: String,
        liveImages: [DOMDetectedImage] = [],
        ogImage: String = "",
        customBlockedPatterns: [String] = []
    ) -> ComicChapter? {
        guard !url.isEmpty else { return nil }
        let doc = try? SwiftSoup.parse(html, url)

        let rawTitle = (try? doc?.title()) ?? ""
        let heading = extractPrimaryHeading(from: doc)
        let (comicTitle, chapterTitle) = splitComicAndChapterTitle(pageTitle: rawTitle, heading: heading, url: url)

        let coverURL = resolveCoverURL(ogImage: ogImage, doc: doc, baseURL: url)
        let nav = extractNavigationLinks(from: doc, baseURL: url)

        var pages: [ComicPageImage] = []
        if !liveImages.isEmpty {
            pages = buildPages(
                fromDOM: liveImages,
                referer: url,
                customBlockedPatterns: customBlockedPatterns
            )
        }

        // 若实时 DOM 图数较少，尝试用 SwiftSoup 从 HTML 中补充提取
        if pages.count < 3, let doc {
            let staticPages = extractStaticImages(
                from: doc,
                baseURL: url,
                customBlockedPatterns: customBlockedPatterns
            )
            if staticPages.count > pages.count {
                pages = staticPages
            }
        }

        guard !pages.isEmpty else { return nil }

        return ComicChapter(
            url: url,
            title: chapterTitle,
            comicTitle: comicTitle,
            coverURL: coverURL.isEmpty ? (pages.first?.url ?? "") : coverURL,
            pages: pages,
            prevURL: nav.prevURL,
            nextURL: nav.nextURL,
            tocURL: nav.tocURL,
            isLocalImport: false
        )
    }

    public static func buildPages(
        fromDOM images: [DOMDetectedImage],
        referer: String,
        customBlockedPatterns: [String]
    ) -> [ComicPageImage] {
        var seen = Set<String>()
        var out: [ComicPageImage] = []
        for item in images {
            let clean = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !seen.contains(clean) else { continue }
            if !item.isCanvas && isBlockedImageURL(clean, customPatterns: customBlockedPatterns) {
                continue
            }
            seen.insert(clean)
            out.append(ComicPageImage(
                index: out.count,
                url: clean,
                referer: referer,
                width: item.width,
                height: item.height,
                isInlineDataURL: item.isCanvas || clean.hasPrefix("data:image/")
            ))
        }
        return out
    }

    public static func extractStaticImages(
        from doc: Document,
        baseURL: String,
        customBlockedPatterns: [String] = []
    ) -> [ComicPageImage] {
        let htmlCopy = (try? doc.outerHtml()) ?? ""
        let workingDoc = (try? SwiftSoup.parse(htmlCopy, baseURL)) ?? doc
        for sel in noiseContainerSelectors {
            _ = try? workingDoc.select(sel).remove()
        }

        // 先尝试优先漫画容器
        var candidateElements: [Element] = []
        for sel in comicContainerSelectors {
            if let container = try? workingDoc.select(sel), !container.isEmpty() {
                let imgs = (try? container.select("img").array()) ?? []
                if imgs.count >= 3 {
                    candidateElements = imgs
                    break
                }
            }
        }
        if candidateElements.isEmpty {
            candidateElements = (try? workingDoc.select("img").array()) ?? []
        }

        var seen = Set<String>()
        var pages: [ComicPageImage] = []
        for img in candidateElements {
            guard let rawURL = resolveImageAttribute(img),
                  let absURL = resolveURL(rawURL, baseURL: baseURL),
                  !seen.contains(absURL) else {
                continue
            }
            if isBlockedImageURL(absURL, customPatterns: customBlockedPatterns) {
                continue
            }
            let width = Int((try? img.attr("width")) ?? "") ?? 0
            let height = Int((try? img.attr("height")) ?? "") ?? 0
            if width > 0 && height > 0 && (width < 200 || height < 150) {
                continue
            }
            seen.insert(absURL)
            pages.append(ComicPageImage(
                index: pages.count,
                url: absURL,
                referer: baseURL,
                width: width,
                height: height
            ))
        }
        return pages
    }

    public static func resolveImageAttribute(_ img: Element) -> String? {
        for attr in lazyAttributes {
            if let val = try? img.attr(attr), !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !isBlockedImageURL(trimmed, customPatterns: []) {
                    return trimmed
                }
            }
        }
        if let srcset = try? img.attr("srcset"), !srcset.isEmpty,
           let best = pickHighestResFromSrcset(srcset) {
            return best
        }
        if let src = try? img.attr("src"), !src.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return src.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    public static func pickHighestResFromSrcset(_ srcset: String) -> String? {
        let entries = srcset.split(separator: ",")
        var bestURL: String?
        var bestWeight: Double = -1
        for rawEntry in entries {
            let tokens = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
            guard let first = tokens.first else { continue }
            var weight: Double = 1
            if tokens.count > 1 {
                let desc = tokens[1].lowercased()
                if desc.hasSuffix("w"), let w = Double(desc.dropLast()) {
                    weight = w
                } else if desc.hasSuffix("x"), let x = Double(desc.dropLast()) {
                    weight = x * 1000
                }
            }
            if weight >= bestWeight {
                bestWeight = weight
                bestURL = String(first)
            }
        }
        return bestURL
    }

    public static func isBlockedImageURL(_ urlString: String, customPatterns: [String]) -> Bool {
        let lower = urlString.lowercased()
        if lower.hasPrefix("data:image/svg") || lower.hasSuffix(".svg") || lower.contains(".svg?") {
            return true
        }
        if lower.hasPrefix("javascript:") || lower.hasPrefix("blob:") {
            return true
        }
        for noise in noiseURLPatterns {
            if lower.contains(noise) {
                return true
            }
        }
        for rawPattern in customPatterns {
            let trimmed = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("/") && trimmed.count > 2,
               let lastSlash = trimmed.lastIndex(of: "/"),
               lastSlash > trimmed.startIndex {
                let pattern = String(trimmed[trimmed.index(after: trimmed.startIndex)..<lastSlash])
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let range = NSRange(urlString.startIndex..., in: urlString)
                    if regex.firstMatch(in: urlString, range: range) != nil {
                        return true
                    }
                }
            } else if lower.contains(trimmed.lowercased()) {
                return true
            }
        }
        return false
    }

    public static func resolveURL(_ raw: String, baseURL: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("#"),
              !trimmed.lowercased().hasPrefix("javascript:") else {
            return nil
        }
        if trimmed.hasPrefix("data:image/") {
            return trimmed
        }
        guard let base = URL(string: baseURL) else {
            return URL(string: trimmed)?.absoluteString
        }
        if trimmed.hasPrefix("//") {
            let scheme = base.scheme ?? "https"
            return "\(scheme):\(trimmed)"
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL.absoluteString
    }

    public static func isSameURL(_ a: String, _ b: String) -> Bool {
        guard let ka = ComicChapter.normalizeURLKey(a),
              let kb = ComicChapter.normalizeURLKey(b) else {
            return a == b
        }
        return ka == kb
    }

    private static func extractPrimaryHeading(from doc: Document?) -> String {
        guard let doc else { return "" }
        for sel in ["h1", ".chapter-title", ".episode-title", ".comic-title", "h2"] {
            if let text = try? doc.select(sel).first()?.text().trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty, text.count <= 120 {
                return text
            }
        }
        return ""
    }

    private static func resolveCoverURL(ogImage: String, doc: Document?, baseURL: String) -> String {
        if !ogImage.isEmpty { return ogImage }
        if let doc {
            for sel in ["meta[property=og:image]", "meta[name=twitter:image]"] {
                if let content = try? doc.select(sel).first()?.attr("content"),
                   let abs = resolveURL(content, baseURL: baseURL) {
                    return abs
                }
            }
        }
        return ""
    }

    public static func splitComicAndChapterTitle(pageTitle: String, heading: String, url: String) -> (comic: String, chapter: String) {
        let cleanPage = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHeading = heading.trimmingCharacters(in: .whitespacesAndNewlines)

        let separators = [" - ", " _ ", " | ", " — ", " – ", "_", "｜"]
        var segments: [String] = [cleanPage]
        for sep in separators where cleanPage.contains(sep) {
            segments = cleanPage.components(separatedBy: sep)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if segments.count >= 2 { break }
        }

        let chapterRegex = try? NSRegularExpression(
            pattern: "(第\\s*[0-9一二三四五六七八九十百千两]+\\s*[话話章回卷节節]|ep\\.?\\s*\\d+|episode\\s*\\d+|ch\\.?\\s*\\d+|chapter\\s*\\d+|\\d+\\s*화)",
            options: [.caseInsensitive]
        )

        func looksLikeChapter(_ s: String) -> Bool {
            guard let chapterRegex else { return false }
            let range = NSRange(s.startIndex..., in: s)
            return chapterRegex.firstMatch(in: s, range: range) != nil
        }

        var chapterTitle = cleanHeading
        var comicTitle = ""

        if segments.count >= 2 {
            if let chSeg = segments.first(where: { looksLikeChapter($0) }) {
                if chapterTitle.isEmpty { chapterTitle = chSeg }
                comicTitle = segments.first(where: { $0 != chSeg && !looksLikeSiteName($0) }) ?? segments[0]
            } else {
                comicTitle = segments[0]
                if chapterTitle.isEmpty { chapterTitle = segments[1] }
            }
        } else {
            comicTitle = cleanPage
            if chapterTitle.isEmpty { chapterTitle = cleanPage }
        }

        if comicTitle.isEmpty {
            comicTitle = URL(string: url)?.host ?? "未命名漫画"
        }
        if chapterTitle.isEmpty {
            chapterTitle = "当前章节"
        }
        return (comicTitle, chapterTitle)
    }

    private static func looksLikeSiteName(_ s: String) -> Bool {
        let lower = s.lowercased()
        let words = ["漫画", "韓漫", "韩漫", "在线阅读", "免费阅读", "免费看", "webtoon", "manhwa", "manga", "comic", ".com", ".net", ".org"]
        return words.contains(where: { lower.contains($0) }) && s.count <= 24
    }

    private static func extractNavigationLinks(from doc: Document?, baseURL: String) -> (prevURL: String, nextURL: String, tocURL: String) {
        guard let doc else { return ("", "", "") }
        var prevURL = ""
        var nextURL = ""
        var tocURL = ""

        // 1. 优先 <link rel="next/prev">
        if let href = try? doc.select("link[rel=next]").first()?.attr("href"),
           let abs = resolveURL(href, baseURL: baseURL), !isSameURL(abs, baseURL) {
            nextURL = abs
        }
        if let href = try? doc.select("link[rel=prev]").first()?.attr("href"),
           let abs = resolveURL(href, baseURL: baseURL), !isSameURL(abs, baseURL) {
            prevURL = abs
        }

        // 2. 扫描所有 <a> 标签文本、rel、class 与 title
        let anchors = (try? doc.select("a[href]").array()) ?? []
        for a in anchors {
            guard let href = try? a.attr("href"),
                  let abs = resolveURL(href, baseURL: baseURL),
                  !isSameURL(abs, baseURL) else { continue }

            let text = ((try? a.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let titleAttr = ((try? a.attr("title")) ?? "").lowercased()
            let relAttr = ((try? a.attr("rel")) ?? "").lowercased()
            let clsAttr = ((try? a.className()) ?? "").lowercased()
            let combined = "\(text) \(titleAttr)"

            if nextURL.isEmpty {
                if relAttr == "next"
                    || clsAttr.contains("next-chap")
                    || clsAttr.contains("next_page")
                    || nextKeywords.contains(where: { text == $0 || (text.count <= 14 && combined.contains($0)) }) {
                    nextURL = abs
                    continue
                }
            }
            if prevURL.isEmpty {
                if relAttr == "prev"
                    || clsAttr.contains("prev-chap")
                    || clsAttr.contains("prev_page")
                    || prevKeywords.contains(where: { text == $0 || (text.count <= 14 && combined.contains($0)) }) {
                    prevURL = abs
                    continue
                }
            }
            if tocURL.isEmpty {
                if clsAttr.contains("catalog")
                    || clsAttr.contains("mulu")
                    || clsAttr.contains("chapter-list")
                    || clsAttr.contains("toc")
                    || tocKeywords.contains(where: { text == $0 || (text.count <= 14 && combined.contains($0)) }) {
                    tocURL = abs
                    continue
                }
            }
        }

        // 3. 若仍未找到目录链接，从面包屑导航中取倒数第二个同站链接（常见结构：首页 > 分类 > 漫画详情页 > 当前话）
        if tocURL.isEmpty,
           let crumbs = try? doc.select("nav.breadcrumb a[href], .breadcrumb a[href], .crumb a[href], .crumbs a[href], .position a[href]").array(),
           crumbs.count >= 2 {
            for a in crumbs.reversed() {
                guard let href = try? a.attr("href"),
                      let abs = resolveURL(href, baseURL: baseURL),
                      !isSameURL(abs, baseURL),
                      let parsed = URL(string: abs),
                      parsed.path != "/" && !parsed.path.isEmpty else { continue }
                tocURL = abs
                break
            }
        }

        return (prevURL, nextURL, tocURL)
    }
}
