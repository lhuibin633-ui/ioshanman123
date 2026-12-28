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

    public func fetchToc(urlString: String) async throws -> [ComicTocItem] {
        var staticItems: [ComicTocItem] = []
        var lastError: Error?

        do {
            let fetched = try await fetchHTML(urlString: urlString)
            staticItems = ComicTocExtractor.extractToc(fromHTML: fetched.html, baseURL: fetched.finalURL)
            if staticItems.count >= 5 {
                return staticItems
            }
        } catch {
            lastError = error
        }

        if let url = URL(string: urlString),
           let rendered = try? await HiddenComicWebFetcher.shared.fetchRenderedPage(url: url, minImageCount: 1, timeout: 14) {
            let renderedItems = ComicTocExtractor.extractToc(fromHTML: rendered.html, baseURL: rendered.finalURL)
            if renderedItems.count > staticItems.count {
                return renderedItems
            }
        }

        if !staticItems.isEmpty { return staticItems }
        if let lastError { throw lastError }
        return []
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
