import Foundation
import WebKit

public enum ComicFetchError: LocalizedError, Sendable {
    case invalidURL(String)
    case httpStatus(Int)
    case noComicImagesFound
    case timeout

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "无效网址：\(raw)"
        case .httpStatus(let code): return "页面请求失败（HTTP \(code)）"
        case .noComicImagesFound: return "未在当前页面识别到足够的漫画高清图片"
        case .timeout: return "网页加载超时"
        }
    }
}

/// 双通道漫画章节/目录抓取器：
/// 1. 优先同步 WKWebView Cookie 使用高速 URLSession 抓取静态 HTML；
/// 2. 若页面依赖 JS 动态拼装漫画图片列表，自动回退至离屏隐藏 WKWebView 渲染提取。
public final class ComicPageFetcher: @unchecked Sendable {
    public static let shared = ComicPageFetcher()

    public static let mobileSafariUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 16
            config.timeoutIntervalForResource = 28
            config.httpShouldSetCookies = true
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config)
        }
    }

    public func cookieHeader(for url: URL) async -> String? {
        let wkCookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            Task { @MainActor in
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                    continuation.resume(returning: cookies)
                }
            }
        }
        guard let host = url.host?.lowercased() else { return nil }
        let isSecure = url.scheme?.lowercased() == "https"
        let path = url.path.isEmpty ? "/" : url.path

        let matched = wkCookies.filter { cookie in
            if let expires = cookie.expiresDate, expires < Date() { return false }
            if cookie.isSecure && !isSecure { return false }
            let domain = cookie.domain.lowercased()
            let domainMatch: Bool
            if domain.hasPrefix(".") {
                let bare = String(domain.dropFirst())
                domainMatch = host == bare || host.hasSuffix(domain)
            } else {
                domainMatch = host == domain
            }
            return domainMatch && path.hasPrefix(cookie.path)
        }
        guard !matched.isEmpty else { return nil }
        return HTTPCookie.requestHeaderFields(with: matched)["Cookie"]
    }

    public func fetchHTML(urlString: String, referer: String? = nil, timeout: TimeInterval = 16) async throws -> (html: String, finalURL: String) {
        guard let url = URL(string: urlString) else {
            throw ComicFetchError.invalidURL(urlString)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(Self.mobileSafariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,ko;q=0.8,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        if let referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let cookies = await cookieHeader(for: url) {
            request.setValue(cookies, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
            throw ComicFetchError.httpStatus(http.statusCode)
        }
        let html = decodeHTML(data: data)
        let finalURL = response.url?.absoluteString ?? urlString
        return (html, finalURL)
    }

    public func fetchAndExtractChapter(
        urlString: String,
        referer: String? = nil,
        customBlockedPatterns: [String] = [],
        allowWebViewFallback: Bool = true
    ) async throws -> ComicChapter {
        var lastError: Error = ComicFetchError.noComicImagesFound

        // 1. 先尝试高速 URLSession 静态提取
        do {
            let fetched = try await fetchHTML(urlString: urlString, referer: referer)
            if let chapter = ComicExtractor.extractChapter(
                fromHTML: fetched.html,
                url: fetched.finalURL,
                customBlockedPatterns: customBlockedPatterns
            ), chapter.pages.count >= 3 {
                return chapter
            }
        } catch {
            lastError = error
        }

        // 2. 回退到离屏 WKWebView（支持 JS 动态渲染、懒加载、防盗链 Cookie）
        guard allowWebViewFallback, let targetURL = URL(string: urlString) else {
            throw lastError
        }
        let rendered = try await HiddenComicWebFetcher.shared.fetchRenderedPage(url: targetURL, minImageCount: 3, timeout: 18)
        if let chapter = ComicExtractor.extractChapter(
            fromHTML: rendered.html,
            url: rendered.finalURL,
            liveImages: rendered.liveImages,
            ogImage: rendered.ogImage,
            customBlockedPatterns: customBlockedPatterns
        ), !chapter.pages.isEmpty {
            return chapter
        }
        throw lastError
    }

    /// 抓取完整漫画话数目录：
    /// 1. 自动识别并跳转「查看全部章节 / 完整目录」子页；
    /// 2. 自动并发抓取 `<select>` / 页码条分页目录，或顺序跟随「下一页」抓取全部目录页；
    /// 3. 若页面存在「展开全部 / 加载更多」JS 按钮、或静态话数不完整（含缺失当前阅读话），自动通过离屏 WKWebView 点击展开并合并补全。
    public func fetchToc(urlString: String, currentChapterURL: String? = nil) async throws -> [ComicTocItem] {
        var bestItems: [ComicTocItem] = []
        var staticExpanded = false
        var staticHasExpandControl = false
        var lastError: Error?

        if !urlString.isEmpty {
            do {
                let fetched = try await fetchHTML(urlString: urlString)
                let resolved = await resolveCompleteToc(
                    initialHTML: fetched.html,
                    initialURL: fetched.finalURL
                )
                bestItems = resolved.items
                staticExpanded = resolved.expanded
                staticHasExpandControl = resolved.hasExpandControl
            } catch {
                lastError = error
            }

            let missingCurrentChapter: Bool = {
                guard let cur = currentChapterURL, !cur.isEmpty else { return false }
                return !bestItems.contains(where: { ComicExtractor.isSameURL($0.url, cur) })
            }()

            // 若静态页存在「展开全部/加载更多」控件、未发生静态分页且话数少于 80、或不包含当前正在看的话数，调用离屏 WebView 深度展开
            let shouldTryWebViewExpand = staticHasExpandControl
                || bestItems.count < 5
                || (!staticExpanded && (bestItems.count < 80 || missingCurrentChapter))

            if shouldTryWebViewExpand,
               let url = URL(string: urlString),
               let rendered = try? await HiddenComicWebFetcher.shared.fetchRenderedTocPage(url: url, timeout: 18) {
                let resolvedRendered = await resolveCompleteToc(
                    initialHTML: rendered.html,
                    initialURL: rendered.finalURL.isEmpty ? urlString : rendered.finalURL
                )
                bestItems = ComicTocExtractor.mergeBestCandidates(bestItems, resolvedRendered.items)
            }
        }

        // 兜底：若目录页抓到的话数仍极少，尝试从当前章节页内嵌目录（如 <select> 选话框）或上级路径推断详情页补全
        if bestItems.count < 3, let curURL = currentChapterURL, !curURL.isEmpty {
            if !ComicExtractor.isSameURL(curURL, urlString),
               let chapterPage = try? await fetchHTML(urlString: curURL) {
                let embedded = ComicTocExtractor.extractToc(fromHTML: chapterPage.html, baseURL: chapterPage.finalURL)
                bestItems = ComicTocExtractor.mergeBestCandidates(bestItems, embedded)
            }

            if bestItems.count < 3, let parentURL = inferParentTocURL(fromChapterURL: curURL),
               !ComicExtractor.isSameURL(parentURL, urlString),
               !ComicExtractor.isSameURL(parentURL, curURL) {
                if let fetched = try? await fetchHTML(urlString: parentURL) {
                    let resolved = await resolveCompleteToc(
                        initialHTML: fetched.html,
                        initialURL: fetched.finalURL
                    )
                    bestItems = ComicTocExtractor.mergeBestCandidates(bestItems, resolved.items)
                }
                if bestItems.count < 5,
                   let pURL = URL(string: parentURL),
                   let rendered = try? await HiddenComicWebFetcher.shared.fetchRenderedTocPage(url: pURL, timeout: 15) {
                    let resolved = await resolveCompleteToc(
                        initialHTML: rendered.html,
                        initialURL: rendered.finalURL.isEmpty ? parentURL : rendered.finalURL
                    )
                    bestItems = ComicTocExtractor.mergeBestCandidates(bestItems, resolved.items)
                }
            }
        }

        if !bestItems.isEmpty { return bestItems }
        if let lastError { throw lastError }
        return []
    }

    private func resolveCompleteToc(
        initialHTML: String,
        initialURL: String
    ) async -> (items: [ComicTocItem], expanded: Bool, hasExpandControl: Bool) {
        var activeURL = initialURL
        var analysis = ComicTocExtractor.analyzeTocPage(fromHTML: initialHTML, baseURL: initialURL)
        var expanded = false

        // 1. 若当前页是漫画简介页且存在「查看全部章节 / 完整目录」独立页面链接，优先跳转至完整目录页
        if let fullURL = analysis.fullTocURL, !ComicExtractor.isSameURL(fullURL, activeURL) {
            if let fullPage = try? await fetchHTML(urlString: fullURL, referer: activeURL) {
                let fullAnalysis = ComicTocExtractor.analyzeTocPage(fromHTML: fullPage.html, baseURL: fullPage.finalURL)
                if fullAnalysis.items.count > analysis.items.count
                    || fullAnalysis.paginatedURLs.count >= 2
                    || fullAnalysis.nextPageURL != nil {
                    activeURL = fullPage.finalURL
                    analysis = fullAnalysis
                    expanded = true
                }
            }
        }

        // 2. 优先使用 <select> 或页码导航条提供的全部分页 URL（并发批次抓取）
        if analysis.paginatedURLs.count >= 2 {
            let maxPages = 60
            let pageURLs = Array(analysis.paginatedURLs.prefix(maxPages))
            let firstKey = ComicChapter.normalizeURLKey(activeURL) ?? activeURL
            var pagesByIndex: [Int: [ComicTocItem]] = [:]
            var pendingIndices: [(index: Int, url: String)] = []

            for (idx, pageURL) in pageURLs.enumerated() {
                let key = ComicChapter.normalizeURLKey(pageURL) ?? pageURL
                if key == firstKey {
                    pagesByIndex[idx] = analysis.items
                } else {
                    pendingIndices.append((idx, pageURL))
                }
            }

            let referer = activeURL
            let chunkSize = 4
            var cursor = 0
            while cursor < pendingIndices.count {
                let end = min(pendingIndices.count, cursor + chunkSize)
                let batch = Array(pendingIndices[cursor..<end])
                cursor = end

                let batchResults = await withTaskGroup(of: (Int, [ComicTocItem]).self) { group in
                    for entry in batch {
                        group.addTask { [weak self] in
                            guard let self else { return (entry.index, []) }
                            guard let fetched = try? await self.fetchHTML(
                                urlString: entry.url,
                                referer: referer
                            ) else {
                                return (entry.index, [])
                            }
                            return (entry.index, ComicTocExtractor.extractToc(fromHTML: fetched.html, baseURL: fetched.finalURL))
                        }
                    }
                    var out: [(Int, [ComicTocItem])] = []
                    for await pair in group {
                        out.append(pair)
                    }
                    return out
                }

                for (idx, items) in batchResults where !items.isEmpty {
                    pagesByIndex[idx] = items
                }
            }

            let orderedPages = (0..<pageURLs.count).compactMap { pagesByIndex[$0] }
            let merged = ComicTocExtractor.mergePaginatedTocPages(orderedPages.isEmpty ? [analysis.items] : orderedPages)
            return (merged, true, analysis.hasExpandControl)
        }

        // 3. 若存在「下一页 / 下一頁 / Next」链接，顺序翻页抓取全部分页目录
        if var nextURL = analysis.nextPageURL {
            let maxPages = 50
            var visited = Set<String>([ComicChapter.normalizeURLKey(activeURL) ?? activeURL])
            var collectedPages: [[ComicTocItem]] = [analysis.items]
            var seenURLs = Set<String>(analysis.items.map { ComicChapter.normalizeURLKey($0.url) ?? $0.url })
            var referer = activeURL
            var emptyStreak = 0

            while collectedPages.count < maxPages {
                let key = ComicChapter.normalizeURLKey(nextURL) ?? nextURL
                if visited.contains(key) { break }
                visited.insert(key)

                guard let fetched = try? await fetchHTML(urlString: nextURL, referer: referer) else {
                    break
                }
                let pageAnalysis = ComicTocExtractor.analyzeTocPage(fromHTML: fetched.html, baseURL: fetched.finalURL)
                guard !pageAnalysis.items.isEmpty else { break }

                let newCount = pageAnalysis.items.reduce(0) { acc, item in
                    let k = ComicChapter.normalizeURLKey(item.url) ?? item.url
                    return acc + (seenURLs.contains(k) ? 0 : 1)
                }
                for item in pageAnalysis.items {
                    seenURLs.insert(ComicChapter.normalizeURLKey(item.url) ?? item.url)
                }

                if newCount == 0 {
                    emptyStreak += 1
                    if emptyStreak >= 2 { break }
                } else {
                    emptyStreak = 0
                    collectedPages.append(pageAnalysis.items)
                }

                referer = fetched.finalURL
                guard let following = pageAnalysis.nextPageURL else { break }
                nextURL = following
            }

            let merged = ComicTocExtractor.mergePaginatedTocPages(collectedPages)
            return (merged, collectedPages.count > 1 || expanded, analysis.hasExpandControl)
        }

        return (analysis.items, expanded, analysis.hasExpandControl)
    }

    /// 当章节页未提供目录链接时，按常见路径规则推断上一级漫画详情页 URL（如 /comic/123/ep5.html -> /comic/123/）
    private func inferParentTocURL(fromChapterURL raw: String) -> String? {
        guard var comps = URLComponents(string: raw) else { return nil }
        let segments = comps.path.split(separator: "/").map(String.init)
        guard segments.count >= 2 else { return nil }
        comps.query = nil
        comps.fragment = nil
        comps.path = "/" + segments.dropLast().joined(separator: "/") + "/"
        return comps.url?.absoluteString
    }

    private func decodeHTML(data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        if let gb = String(data: data, encoding: gb18030) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }
}
