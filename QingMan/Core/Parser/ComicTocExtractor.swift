import Foundation
import SwiftSoup

/// 单页漫画目录解析结果（含正文话数项、完整目录子页链接、分页列表、下一页链接与页内展开按钮提示）
public struct ComicTocPageAnalysis: Sendable {
    public let items: [ComicTocItem]
    public let fullTocURL: String?
    public let paginatedURLs: [String]
    public let nextPageURL: String?
    public let hasExpandControl: Bool

    public init(
        items: [ComicTocItem],
        fullTocURL: String? = nil,
        paginatedURLs: [String] = [],
        nextPageURL: String? = nil,
        hasExpandControl: Bool = false
    ) {
        self.items = items
        self.fullTocURL = fullTocURL
        self.paginatedURLs = paginatedURLs
        self.nextPageURL = nextPageURL
        self.hasExpandControl = hasExpandControl
    }
}

/// 漫画目录页话数列表提取器（支持多容器/分卷合并、下拉选话、分页目录、完整目录跳转与中/韩/英倒序矫正）
public enum ComicTocExtractor {
    private static let tocContainerSelectors: [String] = [
        "#chapter-list",
        "#chapterlist",
        "#chapterlistload",
        "#chapters",
        "#detail-list-select",
        "#list-chapter",
        "#list_block",
        "#episode-list",
        "#mh-chapter-list-ol-0",
        ".chapter-list",
        ".chapters-list",
        ".chapter_list",
        ".chapterlist",
        ".episode-list",
        ".episode_lst",
        ".listing-chapters_wrap",
        ".version-chap",
        ".detail-list-select",
        ".comic-chapters",
        ".comics-chapters",
        ".list_chapters",
        ".list-chapters",
        ".chapters-wrapper",
        ".chapter-items",
        ".chap-list",
        ".all-chapters",
        ".chapter-box",
        ".mulu-list",
        ".box_con #list",
        "ul.chapters",
        "ul.list",
        "ol.list",
    ]

    private static let noiseContainerRegex = makeRegex(
        "(^|[\\s_-])(header|footer|nav|navbar|sidebar|aside|comment|disqus|recommend|related|hot|rank|guess|similar|banner|advert|popup|modal|share|social|breadcrumb|pagination|pager)([\\s_-]|$)"
    )

    private static let tocContainerHintRegex = makeRegex(
        "(chapter|episode|comic|manga|manhwa|toon|mulu|catalog|list)"
    )

    private static let episodePattern = makeRegex(
        "(第\\s*[零一二三四五六七八九十百千万两兩0-9]+\\s*[话話章回卷节節集幕部篇]|ep\\.?\\s*\\d+|episode\\s*\\d+|ch\\.?\\s*\\d+|chapter\\s*\\d+|vol\\.?\\s*\\d+|\\d+\\s*화|\\b[0-9]{1,4}\\s*(话|話|章|回|화)\\b|^(序章|楔子|引子|预告|預告|番外|外传|外傳|特别篇|特別篇|后记|後記|前传|前傳|完结|完結|最终话|最終話|大结局|大結局|prologue|epilogue|special|extra|side\\s*story|season\\s*\\d+|프롤로그|에필로그|외전|특별편|sp\\b))"
    )

    private static let numericLeadingTitleRegex = makeRegex(
        "^\\s*0*\\d{1,4}(\\.\\d+)?(\\s*[-—:_·、.\\s].{0,48})?$"
    )

    private static let ignoreLinkTextRegex = makeRegex(
        "^(首页|首頁|主页|主頁|上一[话話章页頁]|下一[话話章页頁]|上[一]?[页頁]|下[一]?[页頁]|目[录錄]|返回|书架|書架|排行|分类|分類|登录|登錄|注册|註冊|搜索|报错|報錯|加入书架|收藏|取消收藏|开始阅读|開始閱讀|继续阅读|繼續閱讀|最新章[节節]|最新[话話]|更多|展开|展開|收起|尾[页頁]|末[页頁]|查看全部|全部章[节節]|全部[话話]数?|完整目[录錄]|下载|下載|app下载|评论|評論|举报|舉報|正序|倒序|升序|降序)$"
    )

    private static let fullTocExactTextRegex = makeRegex(
        "^(查看全部章[节節]|查看全部[话話]|查看全部|全部章[节節]|全部[话話]数?|完整目[录錄]|全部目[录錄]|查看完整目[录錄]|查看目[录錄]|更多章[节節]|更多[话話]|展开全部章[节節]|展開全部章[節]|展开全部|展開全部|所有章[节節]|章[节節]列表|章[节節]目[录錄]|话数列表|目[录錄]列表|进入目[录錄]|進入目[錄]|点击查看全部|點擊查看全部|all\\s*chapters|full\\s*(catalog|toc|index|list)|view\\s*all\\s*chapters|전체보기|목록보기)$"
    )

    private static let fullTocLooseTextRegex = makeRegex(
        "(全部章[节節]|全部[话話]|完整目[录錄]|全部目[录錄]|查看全部|更多章[节節]|更多[话話]|章[节節]列表|章[节節]目[录錄]|展开全部|展開全部|all\\s*chapters|view\\s*all)"
    )

    private static let fullTocHrefHintRegex = makeRegex(
        "(/(all|list|catalog|chapters|episodes|mulu|indexlist)(/|\\.html?)?$|[?&](all|full|showall)=1)"
    )

    private static let expandControlTextRegex = makeRegex(
        "(展开全部|展開全部|展开更多|展開更多|展开剩余|展開剩餘|显示全部|顯示全部|查看全部|加载更多|加載更多|点击加载更多|點擊加載更多|更多章[节節]|更多[话話]|load\\s*more|show\\s*more|show\\s*all|view\\s*all|expand\\s*all|더보기|전체보기)"
    )

    private static let nextTocPageTextRegex = makeRegex(
        "^(下[一]?[页頁]|下[一]?[页頁]\\s*[（(]?\\d+/\\d+[）)]?|次[页頁]|next\\s*page|next|다음|›|»|>>|>)$"
    )

    private static let pageOptionTextRegex = makeRegex(
        "(第\\s*\\d+\\s*[页頁]|\\d+\\s*[-~—至到]\\s*\\d+|^\\s*\\d+\\s*/\\s*\\d+\\s*$|^\\s*\\d+\\s*$)"
    )

    private static let pageSelectAttrHintRegex = makeRegex(
        "(page|index|list|mulu|jump|pagelist|pager)"
    )

    private static let paginationContainerSelector =
        ".pagination, .pager, .pages, .page, .pagelist, .page-list, .page-nav, .nav-links, .wp-pagenavi, [class*=pagination], [class*=pagelist], [class*=pager]"

    private static let paginationContainerHintRegex = makeRegex(
        "(page|pagination|pagelist|listpage|index-container|pager|next)"
    )

    private static let onclickURLRegex = makeRegex(
        "(?:location\\.href|window\\.location(?:\\.href)?|openChapter|goChapter)\\s*=?\\s*\\(?\\s*['\"]([^'\"]+)['\"]"
    )

    private static let chapterURLPathHintRegex = makeRegex(
        "(/(chapter|chap|ch|episode|ep|view|read|comic|manga|manhwa|detail|show|book)/|\\d+\\.html?$|[?&](chapter|chap|ep|episode|cid|id)=\\d+)"
    )

    private static func makeRegex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex, !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func firstCapture(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex, !text.isEmpty else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    public static func extractToc(fromHTML html: String, baseURL: String) -> [ComicTocItem] {
        analyzeTocPage(fromHTML: html, baseURL: baseURL).items
    }

    public static func analyzeTocPage(fromHTML html: String, baseURL: String) -> ComicTocPageAnalysis {
        guard !html.isEmpty, let doc = try? SwiftSoup.parse(html, baseURL) else {
            return ComicTocPageAnalysis(items: [])
        }
        return analyzeTocPage(from: doc, baseURL: baseURL)
    }

    public static func analyzeTocPage(from doc: Document, baseURL: String) -> ComicTocPageAnalysis {
        let items = extractSinglePageItems(from: doc, baseURL: baseURL)
        let chapterURLSet = Set(items.map { ComicChapter.normalizeURLKey($0.url) ?? $0.url })
        let fullTocURL = extractFullTocURL(in: doc, baseURL: baseURL, chapterURLSet: chapterURLSet)
        let paginatedURLs = extractPaginatedURLs(in: doc, baseURL: baseURL, chapterURLSet: chapterURLSet)
        let nextPageURL = extractNextTocPageURL(in: doc, baseURL: baseURL, chapterURLSet: chapterURLSet)
        let hasExpand = detectExpandControl(in: doc, itemCount: items.count)

        return ComicTocPageAnalysis(
            items: items,
            fullTocURL: fullTocURL,
            paginatedURLs: paginatedURLs,
            nextPageURL: nextPageURL,
            hasExpandControl: hasExpand
        )
    }

    /// 合并多页分页目录并智能剥离每页顶部重复出现的「最新话」预览区，最终整理为正序
    public static func mergePaginatedTocPages(_ pages: [[ComicTocItem]]) -> [ComicTocItem] {
        let nonEmpty = pages.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return [] }
        if nonEmpty.count == 1 {
            return normalizeChronologicalOrder(deduplicateKeepingLast(nonEmpty[0]))
        }

        let head0 = Set(nonEmpty[0].prefix(12).map { ComicChapter.normalizeURLKey($0.url) ?? $0.url })
        let head1 = Set(nonEmpty[1].prefix(12).map { ComicChapter.normalizeURLKey($0.url) ?? $0.url })
        let repeatedHeaderURLs = head0.intersection(head1)

        var repeatedFallback: [ComicTocItem] = []
        var merged: [ComicTocItem] = []
        var seen = Set<String>()

        for page in nonEmpty {
            var mainStartIdx = 0
            if !repeatedHeaderURLs.isEmpty {
                var lastHeaderHit = -1
                let scanLimit = min(page.count, 16)
                for idx in 0..<scanLimit {
                    let key = ComicChapter.normalizeURLKey(page[idx].url) ?? page[idx].url
                    if repeatedHeaderURLs.contains(key) {
                        lastHeaderHit = idx
                    }
                }
                if lastHeaderHit >= 0 && lastHeaderHit < page.count - 1 {
                    for idx in 0...lastHeaderHit {
                        let item = page[idx]
                        let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
                        if repeatedHeaderURLs.contains(key) {
                            repeatedFallback.append(item)
                        }
                    }
                    mainStartIdx = lastHeaderHit + 1
                }
            }

            for idx in mainStartIdx..<page.count {
                let item = page[idx]
                let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
                if seen.insert(key).inserted {
                    merged.append(item)
                }
            }
        }

        for item in repeatedFallback.reversed() {
            let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
            if seen.insert(key).inserted {
                merged.append(item)
            }
        }

        return normalizeChronologicalOrder(merged)
    }

    /// 合并两份候选目录（例如静态抓取与 WebView 展开抓取），以更全的一份为主并补齐缺失项
    public static func mergeBestCandidates(_ primary: [ComicTocItem], _ secondary: [ComicTocItem]) -> [ComicTocItem] {
        guard !primary.isEmpty else { return secondary }
        guard !secondary.isEmpty else { return primary }

        let base = secondary.count > primary.count ? secondary : primary
        let extra = secondary.count > primary.count ? primary : secondary

        var seen = Set(base.map { ComicChapter.normalizeURLKey($0.url) ?? $0.url })
        var combined = base
        var addedExtra = false

        for item in extra {
            let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
            if seen.insert(key).inserted {
                combined.append(item)
                addedExtra = true
            }
        }

        if addedExtra {
            return normalizeChronologicalOrder(combined)
        }
        return base.enumerated().map { idx, item in
            ComicTocItem(title: item.title, url: item.url, index: idx)
        }
    }

    // MARK: - 单页提取

    private static func extractSinglePageItems(from doc: Document, baseURL: String) -> [ComicTocItem] {
        var bestList: [ComicTocItem] = []

        // 1. 常见目录容器：同一选择器命中多个分组/分卷容器时全部合并（如 1-50话、51-100话、番外）
        for sel in tocContainerSelectors {
            guard let containers = try? doc.select(sel).array(), !containers.isEmpty else { continue }
            var mergedForSelector: [ComicTocItem] = []
            for container in containers {
                if isNoiseContainer(container) { continue }
                let part = extractLinks(from: container, baseURL: baseURL, strictEpisodeFilter: false)
                mergedForSelector.append(contentsOf: part)
            }
            let deduped = deduplicateKeepingLast(mergedForSelector)
            if deduped.count > bestList.count {
                bestList = deduped
            }
        }

        // 2. 兼容 WordPress Madara 等单项 li.wp-manga-chapter 结构
        if let wpItems = try? doc.select(".wp-manga-chapter a[href]").array(), !wpItems.isEmpty {
            let extracted = extractAnchorElements(wpItems, baseURL: baseURL, strictEpisodeFilter: false)
            let deduped = deduplicateKeepingLast(extracted)
            if deduped.count > bestList.count {
                bestList = deduped
            }
        }

        // 3. 兼容章节阅读页或目录页内置的 <select><option> 话数选择器
        let selectChapters = extractChapterSelectOptions(in: doc, baseURL: baseURL)
        if selectChapters.count > bestList.count {
            bestList = selectChapters
        }

        // 4. 始终执行全页话数特征扫描，避免命中某个仅有“最新4话”的小容器而漏掉完整目录
        let root: Element = doc.body() ?? doc
        let fullPageEpisodeItems = deduplicateKeepingLast(
            extractLinks(from: root, baseURL: baseURL, strictEpisodeFilter: true)
        )
        if fullPageEpisodeItems.count > bestList.count {
            bestList = fullPageEpisodeItems
        }

        // 5. 若仍偏少（如某些韩漫纯故事标题不含“第X话”），按 URL 路径前缀聚类扫描章节链接群
        if bestList.count < 8 {
            let clustered = extractByURLPathClustering(from: root, baseURL: baseURL)
            if clustered.count > bestList.count {
                bestList = clustered
            }
        }

        return normalizeChronologicalOrder(bestList)
    }

    private static func isNoiseContainer(_ el: Element) -> Bool {
        var cur: Element? = el
        var depth = 0
        while let node = cur, depth < 4 {
            let tag = node.tagName().lowercased()
            if tag == "header" || tag == "footer" || tag == "nav" || tag == "aside" {
                return true
            }
            let idCls = "\(node.id()) \((try? node.className()) ?? "")"
            if matches(noiseContainerRegex, in: idCls) && !matches(tocContainerHintRegex, in: idCls) {
                return true
            }
            cur = node.parent()
            depth += 1
        }
        return false
    }

    private static func extractLinks(
        from root: Element,
        baseURL: String,
        strictEpisodeFilter: Bool
    ) -> [ComicTocItem] {
        let anchors = (try? root.select("a[href], a[data-href], a[data-url], [data-href], [data-chapter-url]").array()) ?? []
        return extractAnchorElements(anchors, baseURL: baseURL, strictEpisodeFilter: strictEpisodeFilter)
    }

    private static func extractAnchorElements(
        _ elements: [Element],
        baseURL: String,
        strictEpisodeFilter: Bool
    ) -> [ComicTocItem] {
        var items: [ComicTocItem] = []
        let baseHost = URL(string: baseURL)?.host?.lowercased()

        for el in elements {
            if strictEpisodeFilter && isNoiseContainer(el) { continue }

            guard let abs = resolveChapterLinkURL(from: el, baseURL: baseURL),
                  let resolvedURL = URL(string: abs),
                  let scheme = resolvedURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }

            // 过滤跨站外链广告
            if let baseHost, let targetHost = resolvedURL.host?.lowercased(),
               !targetHost.hasSuffix(baseHost) && !baseHost.hasSuffix(targetHost) {
                continue
            }

            let title = extractLinkTitle(from: el)
            guard !title.isEmpty, title.count <= 90 else { continue }
            if matches(ignoreLinkTextRegex, in: title) { continue }

            if strictEpisodeFilter {
                let isEp = looksLikeEpisodeTitle(title)
                    || (matches(numericLeadingTitleRegex, in: title) && matches(chapterURLPathHintRegex, in: abs))
                guard isEp else { continue }
            }

            items.append(ComicTocItem(title: title, url: abs, index: items.count))
        }
        return items
    }

    private static func resolveChapterLinkURL(from el: Element, baseURL: String) -> String? {
        for attr in ["href", "data-href", "data-url", "data-chapter-url"] {
            if let raw = try? el.attr(attr) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty,
                   trimmed != "#",
                   !trimmed.hasPrefix("#"),
                   !trimmed.lowercased().hasPrefix("javascript:"),
                   let abs = ComicExtractor.resolveURL(trimmed, baseURL: baseURL) {
                    return abs
                }
            }
        }
        if let onclick = try? el.attr("onclick"),
           let raw = firstCapture(onclickURLRegex, in: onclick),
           let abs = ComicExtractor.resolveURL(raw, baseURL: baseURL) {
            return abs
        }
        return nil
    }

    private static func extractLinkTitle(from el: Element) -> String {
        let rawText = ((try? el.text()) ?? "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawText.isEmpty {
            return rawText
        }
        for attr in ["title", "aria-label", "data-title"] {
            if let val = try? el.attr(attr) {
                let cleaned = val.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        if let alt = try? el.select("img").first()?.attr("alt") {
            let cleaned = alt.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        return ""
    }

    /// 识别章节阅读页或目录页中的 `<select><option>` 选话下拉框（与分页下拉框区分）
    private static func extractChapterSelectOptions(in doc: Document, baseURL: String) -> [ComicTocItem] {
        guard let selects = try? doc.select("select").array() else { return [] }
        var best: [ComicTocItem] = []

        for select in selects {
            guard let options = try? select.select("option").array(), options.count >= 5 else { continue }
            var items: [ComicTocItem] = []
            var episodeLikeCount = 0
            var pageRangeCount = 0

            for opt in options {
                let rawVal = ((try? opt.attr("value")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawVal.isEmpty,
                      let abs = ComicExtractor.resolveURL(rawVal, baseURL: baseURL),
                      isSameOrigin(abs, baseURL) else { continue }
                let label = ((try? opt.text()) ?? "")
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty, label.count <= 90 else { continue }

                if matches(pageOptionTextRegex, in: label) && !looksLikeEpisodeTitle(label) {
                    pageRangeCount += 1
                }
                if looksLikeEpisodeTitle(label) || matches(numericLeadingTitleRegex, in: label) {
                    episodeLikeCount += 1
                }
                items.append(ComicTocItem(title: label, url: abs, index: items.count))
            }

            // 排除分页选择器（例如“第1页”、“1-50话”范围分页）
            guard items.count >= 5 else { continue }
            if pageRangeCount * 2 >= items.count { continue }
            let selectHint = "\(select.id()) \((try? select.className()) ?? "") \((try? select.attr("name")) ?? "")".lowercased()
            let looksLikeChapterSelect = episodeLikeCount * 2 >= items.count
                || selectHint.contains("chapter")
                || selectHint.contains("episode")
                || selectHint.contains("chap")

            if looksLikeChapterSelect {
                let deduped = deduplicateKeepingLast(items)
                if deduped.count > best.count {
                    best = deduped
                }
            }
        }
        return best
    }

    /// 按同目录 URL 路径前缀聚类（兜底处理全为纯剧情名、不带“第X话”的韩漫目录页）
    private static func extractByURLPathClustering(from root: Element, baseURL: String) -> [ComicTocItem] {
        guard let anchors = try? root.select("a[href]").array(), !anchors.isEmpty else { return [] }
        let baseHost = URL(string: baseURL)?.host?.lowercased()
        var buckets: [String: [ComicTocItem]] = [:]

        for a in anchors {
            if isNoiseContainer(a) { continue }
            guard let abs = resolveChapterLinkURL(from: a, baseURL: baseURL),
                  let url = URL(string: abs),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }
            if let baseHost, let host = url.host?.lowercased(),
               !host.hasSuffix(baseHost) && !baseHost.hasSuffix(host) {
                continue
            }
            let title = extractLinkTitle(from: a)
            guard title.count >= 2, title.count <= 70, !matches(ignoreLinkTextRegex, in: title) else { continue }

            let comps = url.pathComponents.filter { $0 != "/" }
            guard comps.count >= 2 else { continue }
            let prefix = "/" + comps.dropLast().joined(separator: "/")
            let last = comps.last ?? ""
            guard last.rangeOfCharacter(from: .decimalDigits) != nil || matches(chapterURLPathHintRegex, in: abs) else {
                continue
            }
            buckets[prefix, default: []].append(ComicTocItem(title: title, url: abs, index: 0))
        }

        let bestBucket = buckets.values
            .map { deduplicateKeepingLast($0) }
            .filter { $0.count >= 6 }
            .max(by: { $0.count < $1.count }) ?? []

        return bestBucket
    }

    private static func deduplicateKeepingLast(_ items: [ComicTocItem]) -> [ComicTocItem] {
        var lastIndexByURL: [String: Int] = [:]
        lastIndexByURL.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
            lastIndexByURL[key] = index
        }

        var result: [ComicTocItem] = []
        result.reserveCapacity(lastIndexByURL.count)
        for (index, item) in items.enumerated() {
            let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
            if lastIndexByURL[key] == index {
                result.append(ComicTocItem(title: item.title, url: item.url, index: result.count))
            }
        }
        return result
    }

    // MARK: - 完整目录入口 / 分页 / 页内展开按钮检测

    private static func isSameOrigin(_ a: String, _ b: String) -> Bool {
        guard let ua = URL(string: a), let ub = URL(string: b) else { return false }
        return ua.scheme?.lowercased() == ub.scheme?.lowercased()
            && ua.host?.lowercased() == ub.host?.lowercased()
            && ua.port == ub.port
    }

    private static func extractFullTocURL(
        in doc: Document,
        baseURL: String,
        chapterURLSet: Set<String>
    ) -> String? {
        guard let anchors = try? doc.select("a[href]").array() else { return nil }
        var bestURL: String?
        var bestScore = 0

        for anchor in anchors {
            guard let rawHref = try? anchor.attr("href"),
                  let url = ComicExtractor.resolveURL(rawHref, baseURL: baseURL),
                  !ComicExtractor.isSameURL(url, baseURL),
                  isSameOrigin(url, baseURL),
                  let parsed = URL(string: url),
                  parsed.path != "/" && !parsed.path.isEmpty else {
                continue
            }
            let key = ComicChapter.normalizeURLKey(url) ?? url
            if chapterURLSet.contains(key) { continue }

            let text = extractLinkTitle(from: anchor)
            guard !text.isEmpty, text.count <= 26 else { continue }

            var score = 0
            if matches(fullTocExactTextRegex, in: text) {
                score = 100
            } else if matches(fullTocLooseTextRegex, in: text) {
                score = 80
            } else if matches(fullTocHrefHintRegex, in: url)
                && (text.contains("目录") || text.contains("目錄") || text.contains("章节") || text.contains("章節") || text.contains("话") || text.contains("全部") || text.contains("更多")) {
                score = 75
            }

            if score > 0 && matches(fullTocHrefHintRegex, in: url) {
                score += 15
            }

            if score > bestScore {
                bestScore = score
                bestURL = url
            }
        }
        return bestURL
    }

    private static func extractPaginatedURLs(
        in doc: Document,
        baseURL: String,
        chapterURLSet: Set<String>
    ) -> [String] {
        // 1. 优先 <select><option> 分页下拉框
        var bestURLs = extractSelectPaginatedURLs(in: doc, baseURL: baseURL)

        // 2. 扫描页码导航条（如 1 2 3 4 5 / ?page=2 / /page/2）
        let barURLs = extractNumericPaginationBarURLs(in: doc, baseURL: baseURL, chapterURLSet: chapterURLSet)
        if barURLs.count > bestURLs.count {
            bestURLs = barURLs
        }

        return bestURLs
    }

    private static func extractSelectPaginatedURLs(in doc: Document, baseURL: String) -> [String] {
        guard let selects = try? doc.select("select").array() else { return [] }
        var bestURLs: [String] = []

        for select in selects {
            guard let options = try? select.select("option").array() else { continue }
            var urls: [String] = []
            var seen = Set<String>()
            var pageLikeCount = 0

            for option in options {
                let rawVal = ((try? option.attr("value")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let resolved = ComicExtractor.resolveURL(rawVal, baseURL: baseURL),
                      isSameOrigin(resolved, baseURL) else { continue }
                let key = ComicChapter.normalizeURLKey(resolved) ?? resolved
                if seen.insert(key).inserted {
                    urls.append(resolved)
                }
                let label = ((try? option.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if matches(pageOptionTextRegex, in: label) {
                    pageLikeCount += 1
                }
            }

            guard urls.count >= 2 else { continue }
            let attrHint = "\(select.id()) \((try? select.className()) ?? "") \((try? select.attr("name")) ?? "") \((try? select.attr("onchange")) ?? "")"
            let isPageSelect = pageLikeCount * 2 >= urls.count || matches(pageSelectAttrHintRegex, in: attrHint)
            if isPageSelect && urls.count > bestURLs.count {
                bestURLs = urls
            }
        }
        return bestURLs
    }

    private static func extractNumericPaginationBarURLs(
        in doc: Document,
        baseURL: String,
        chapterURLSet: Set<String>
    ) -> [String] {
        guard let containers = try? doc.select(paginationContainerSelector).array(), !containers.isEmpty else {
            return []
        }

        let baseKey = ComicChapter.normalizeURLKey(baseURL) ?? baseURL
        var bestURLs: [String] = []

        for container in containers {
            guard let anchors = try? container.select("a[href]").array() else { continue }
            var pageEntries: [(pageNum: Int, url: String)] = []
            var seen = Set<String>([baseKey])

            for a in anchors {
                guard let href = try? a.attr("href"),
                      let abs = ComicExtractor.resolveURL(href, baseURL: baseURL),
                      isSameOrigin(abs, baseURL) else { continue }
                let key = ComicChapter.normalizeURLKey(abs) ?? abs
                if chapterURLSet.contains(key) || !seen.insert(key).inserted { continue }

                let text = ((try? a.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let pageNum = Int(text), pageNum >= 1 && pageNum <= 200 {
                    pageEntries.append((pageNum, abs))
                } else if matches(pageOptionTextRegex, in: text), let n = firstNumber(in: text), n >= 1 && n <= 200 {
                    pageEntries.append((n, abs))
                }
            }

            guard !pageEntries.isEmpty else { continue }
            pageEntries.sort { $0.pageNum < $1.pageNum }
            var ordered = [baseURL]
            ordered.append(contentsOf: pageEntries.map(\.url))
            if ordered.count >= 2 && ordered.count > bestURLs.count {
                bestURLs = ordered
            }
        }
        return bestURLs
    }

    private static func extractNextTocPageURL(
        in doc: Document,
        baseURL: String,
        chapterURLSet: Set<String>
    ) -> String? {
        var candidates: [(url: String, score: Int)] = []

        if let anchors = try? doc.select("a[href]").array() {
            for anchor in anchors {
                guard let href = try? anchor.attr("href"),
                      let url = ComicExtractor.resolveURL(href, baseURL: baseURL),
                      !ComicExtractor.isSameURL(url, baseURL),
                      isSameOrigin(url, baseURL) else {
                    continue
                }
                let key = ComicChapter.normalizeURLKey(url) ?? url
                if chapterURLSet.contains(key) { continue }

                let text = extractLinkTitle(from: anchor)
                guard !text.isEmpty, text.count <= 16, matches(nextTocPageTextRegex, in: text) else { continue }

                var score = 80
                if text.contains("下一页") || text.contains("下一頁") || text.contains("下页") || text.contains("下頁") {
                    score += 20
                }
                let parentClass = "\((try? anchor.parent()?.className()) ?? "") \((try? anchor.className()) ?? "")"
                if matches(paginationContainerHintRegex, in: parentClass) {
                    score += 15
                }
                candidates.append((url, score))
            }
        }

        if let clickables = try? doc.select("[onclick]").array() {
            for el in clickables {
                let text = extractLinkTitle(from: el)
                guard matches(nextTocPageTextRegex, in: text) else { continue }
                let onclick = (try? el.attr("onclick")) ?? ""
                guard let raw = firstCapture(onclickURLRegex, in: onclick),
                      let url = ComicExtractor.resolveURL(raw, baseURL: baseURL),
                      !ComicExtractor.isSameURL(url, baseURL),
                      isSameOrigin(url, baseURL) else { continue }
                candidates.append((url, 75))
            }
        }

        candidates.sort { $0.score > $1.score }
        return candidates.first?.url
    }

    private static func detectExpandControl(in doc: Document, itemCount: Int) -> Bool {
        // 1. 页面中存在页内“展开全部 / 加载更多 / 显示全部”按钮
        if let nodes = try? doc.select("button, a, span, div").array() {
            for node in nodes.prefix(600) {
                if node.children().size() > 2 { continue }
                let text = ((try? node.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count <= 28 else { continue }
                if matches(expandControlTextRegex, in: text) {
                    let href = ((try? node.attr("href")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if href.isEmpty || href == "#" || href.hasPrefix("#") || href.hasPrefix("javascript:") {
                        return true
                    }
                }
            }
        }
        // 2. 页面文本提到“共 N 话/章”且 N 明显大于当前抓到的数量
        if let bodyText = try? doc.body()?.text(), !bodyText.isEmpty,
           let totalRegex = makeRegex("(?:共|全|更新至第?)\\s*(\\d{2,4})\\s*[话話章回화]"),
           let totalStr = firstCapture(totalRegex, in: bodyText),
           let total = Int(totalStr),
           total > itemCount + 3 {
            return true
        }
        return false
    }

    public static func looksLikeEpisodeTitle(_ title: String) -> Bool {
        matches(episodePattern, in: title)
    }

    /// 很多韩漫站目录默认按「最新话在最前」倒序展示；结合首尾及采样相邻话数趋势智能整理为正序，避免被序章/番外误导
    public static func normalizeChronologicalOrder(_ items: [ComicTocItem]) -> [ComicTocItem] {
        guard items.count >= 3 else {
            return items.enumerated().map { idx, item in
                ComicTocItem(title: item.title, url: item.url, index: idx)
            }
        }

        let extractedNumbers: [Int?] = items.map { chapterNumber(in: $0.title) }
        let numbered = extractedNumbers.compactMap { $0 }

        var shouldReverse = false
        if numbered.count >= 3 {
            var descPairs = 0
            var ascPairs = 0
            for idx in 1..<numbered.count {
                let prev = numbered[idx - 1]
                let cur = numbered[idx]
                if prev > cur {
                    descPairs += 1
                } else if cur > prev {
                    ascPairs += 1
                }
            }
            if descPairs > ascPairs {
                shouldReverse = true
            } else if descPairs == ascPairs, let firstNum = numbered.first, let lastNum = numbered.last, firstNum > lastNum {
                shouldReverse = true
            }
        } else if let firstNum = numbered.first, let lastNum = numbered.last, firstNum > lastNum {
            shouldReverse = true
        }

        let ordered = shouldReverse ? Array(items.reversed()) : items
        return ordered.enumerated().map { idx, item in
            ComicTocItem(title: item.title, url: item.url, index: idx)
        }
    }

    private static func chapterNumber(in title: String) -> Int? {
        let lower = title.lowercased()
        // 忽略“番外1 / 特别篇1 / 预告1”以免在正篇末尾干扰排序判断
        if lower.contains("番外") || lower.contains("特别篇") || lower.contains("特別篇")
            || lower.contains("外传") || lower.contains("外傳") || lower.contains("预告")
            || lower.contains("extra") || lower.contains("special") || lower.contains("외전") {
            return nil
        }
        return firstNumber(in: title)
    }

    private static func firstNumber(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "\\d+") else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let swiftRange = Range(match.range, in: text) else {
            return nil
        }
        return Int(text[swiftRange])
    }
}
