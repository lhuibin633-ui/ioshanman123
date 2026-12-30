import Foundation
import WebKit

/// 离屏隐藏 WKWebView 渲染快照（含 JS 动态渲染后的漫画图片清单）
public struct RenderedComicPage: Sendable {
    public let html: String
    public let finalURL: String
    public let title: String
    public let ogImage: String
    public let liveImages: [DOMDetectedImage]
}

/// 离屏隐藏 WKWebView 抓取器：兼容依赖 JS 异步加载图片列表、懒加载或防盗链 Cookie 的漫画网站
@MainActor
public final class HiddenComicWebFetcher: NSObject {
    public static let shared = HiddenComicWebFetcher()

    private enum FetchMode {
        case chapterImages(minImageCount: Int)
        case tocExpand
    }

    private struct QueuedRequest {
        let url: URL
        let timeout: TimeInterval
        let mode: FetchMode
        let continuation: CheckedContinuation<RenderedComicPage, Error>
    }

    private var webView: WKWebView?
    private var queue: [QueuedRequest] = []
    private var activeRequest: QueuedRequest?
    private var timeoutTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    private func ensureWebView() -> WKWebView {
        if let existing = webView { return existing }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.suppressesIncrementalRendering = false

        if let scriptSource = BundleResourceLoader.loadText(
            name: "ComicDetectorBridge",
            extension: "js",
            subdirectory: "WebScripts"
        ) {
            let userScript = WKUserScript(source: scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            config.userContentController.addUserScript(userScript)
        }

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.navigationDelegate = self
        wv.customUserAgent = ComicPageFetcher.mobileSafariUserAgent
        webView = wv
        return wv
    }

    public func fetchRenderedPage(
        url: URL,
        minImageCount: Int = 3,
        timeout: TimeInterval = 18
    ) async throws -> RenderedComicPage {
        try await withCheckedThrowingContinuation { continuation in
            queue.append(QueuedRequest(
                url: url,
                timeout: timeout,
                mode: .chapterImages(minImageCount: minImageCount),
                continuation: continuation
            ))
            processNextIfIdle()
        }
    }

    /// 专门用于目录页的离屏渲染抓取：自动展开 CSS 折叠、点击「展开全部/加载更多」按钮并触发无限滚动
    public func fetchRenderedTocPage(
        url: URL,
        timeout: TimeInterval = 18
    ) async throws -> RenderedComicPage {
        try await withCheckedThrowingContinuation { continuation in
            queue.append(QueuedRequest(
                url: url,
                timeout: timeout,
                mode: .tocExpand,
                continuation: continuation
            ))
            processNextIfIdle()
        }
    }

    private func processNextIfIdle() {
        guard activeRequest == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        activeRequest = next

        let wv = ensureWebView()
        wv.stopLoading()

        timeoutTask?.cancel()
        pollTask?.cancel()

        timeoutTask = Task { [weak self] in
            let nanos = UInt64(max(4.0, next.timeout) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            await self.captureNowOrFail(errorOnEmpty: ComicFetchError.timeout)
        }

        var request = URLRequest(url: next.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: next.timeout)
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        wv.load(request)
    }

    private func startPostLoadPolling() {
        guard let req = activeRequest else { return }
        switch req.mode {
        case .chapterImages(let targetCount):
            startImageStabilizationPolling(targetCount: targetCount)
        case .tocExpand:
            startTocExpansionPolling()
        }
    }

    private func startTocExpansionPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            var previousLinkCount = -1
            var stableTicks = 0

            for attempt in 0..<8 {
                let waitMs: UInt64 = attempt == 0 ? 550 : 650
                try? await Task.sleep(nanoseconds: waitMs * 1_000_000)
                guard !Task.isCancelled, let wv = self.webView else { return }

                let expandRes = try? await wv.evaluateJavaScript(
                    "window.__qmExpandTocPage ? window.__qmExpandTocPage() : { clicked: 0, linkCount: document.querySelectorAll('a[href], option[value]').length };"
                ) as? [String: Any]
                let clicked = (expandRes?["clicked"] as? NSNumber)?.intValue ?? 0
                let linkCount = (expandRes?["linkCount"] as? NSNumber)?.intValue ?? 0

                if clicked > 0 {
                    stableTicks = 0
                    previousLinkCount = linkCount
                    continue
                }

                if linkCount > previousLinkCount {
                    stableTicks = 0
                    previousLinkCount = linkCount
                } else {
                    stableTicks += 1
                }

                // 连续两次无新增链接且无新展开按钮，认为目录已完整展开
                if (stableTicks >= 2 && attempt >= 2) || attempt == 7 {
                    if let snap = await self.readSnapshot(from: wv) {
                        self.finishActive(with: .success(snap))
                        return
                    }
                }
            }
            await self.captureNowOrFail(errorOnEmpty: ComicFetchError.timeout)
        }
    }

    private func startImageStabilizationPolling(targetCount: Int) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            var previousCount = 0
            var stableTicks = 0

            for attempt in 0..<10 {
                let waitMs: UInt64 = attempt == 0 ? 450 : 500
                try? await Task.sleep(nanoseconds: waitMs * 1_000_000)
                guard !Task.isCancelled, let wv = self.webView else { return }

                // 第 1 次与第 3 次主动触发懒加载滚动，促使 IntersectionObserver 填入真实高清图 URL
                if attempt == 1 || attempt == 3 {
                    _ = try? await wv.evaluateJavaScript("window.__qmTriggerLazyLoad && window.__qmTriggerLazyLoad();")
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }

                if let snap = await self.readSnapshot(from: wv) {
                    let count = snap.liveImages.count
                    if count >= targetCount {
                        if count == previousCount {
                            stableTicks += 1
                        } else {
                            stableTicks = 0
                            previousCount = count
                        }
                        if stableTicks >= 2 || attempt >= 8 {
                            self.finishActive(with: .success(snap))
                            return
                        }
                    } else if attempt == 9 {
                        self.finishActive(with: .success(snap))
                        return
                    }
                }
            }
            await self.captureNowOrFail(errorOnEmpty: ComicFetchError.noComicImagesFound)
        }
    }

    private func captureNowOrFail(errorOnEmpty: Error) async {
        guard let req = activeRequest else { return }
        if let wv = webView, let snap = await readSnapshot(from: wv), !snap.html.isEmpty {
            finishActive(with: .success(RenderedComicPage(
                html: snap.html,
                finalURL: snap.finalURL.isEmpty ? req.url.absoluteString : snap.finalURL,
                title: snap.title,
                ogImage: snap.ogImage,
                liveImages: snap.liveImages
            )))
        } else {
            finishActive(with: .failure(errorOnEmpty))
        }
    }

    private func readSnapshot(from webView: WKWebView) async -> RenderedComicPage? {
        let js = """
        (function() {
          if (typeof window.__qmSnapshotComic === 'function') {
            return window.__qmSnapshotComic();
          }
          return {
            url: window.location.href || '',
            title: document.title || '',
            ogImage: '',
            images: [],
            html: document.documentElement ? document.documentElement.outerHTML : ''
          };
        })();
        """
        guard let result = try? await webView.evaluateJavaScript(js) as? [String: Any],
              let html = result["html"] as? String else {
            return nil
        }

        let rawImages = (result["images"] as? [[String: Any]]) ?? []
        let parsedImages: [DOMDetectedImage] = rawImages.compactMap { dict in
            guard let url = dict["url"] as? String, !url.isEmpty else { return nil }
            let width = (dict["width"] as? NSNumber)?.intValue ?? 0
            let height = (dict["height"] as? NSNumber)?.intValue ?? 0
            let score = (dict["score"] as? NSNumber)?.intValue ?? 0
            let isCanvas = (dict["isCanvas"] as? Bool) ?? false
            return DOMDetectedImage(url: url, width: width, height: height, score: score, isCanvas: isCanvas)
        }

        return RenderedComicPage(
            html: html,
            finalURL: result["url"] as? String ?? "",
            title: result["title"] as? String ?? "",
            ogImage: result["ogImage"] as? String ?? "",
            liveImages: parsedImages
        )
    }

    private func finishActive(with result: Result<RenderedComicPage, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        pollTask?.cancel()
        pollTask = nil

        guard let req = activeRequest else { return }
        activeRequest = nil
        webView?.stopLoading()

        switch result {
        case .success(let page):
            req.continuation.resume(returning: page)
        case .failure(let error):
            req.continuation.resume(throwing: error)
        }

        processNextIfIdle()
    }
}

extension HiddenComicWebFetcher: WKNavigationDelegate {
    nonisolated public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            self?.startPostLoadPolling()
        }
    }

    nonisolated public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        Task { @MainActor [weak self] in
            self?.finishActive(with: .failure(error))
        }
    }

    nonisolated public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        Task { @MainActor [weak self] in
            self?.finishActive(with: .failure(error))
        }
    }
}

/// 统一读取 App Bundle 内的文本/JSON 资源
public enum BundleResourceLoader {
    public static func url(name: String, extension ext: String, subdirectory: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources/\(subdirectory)")
    }

    public static func loadText(name: String, extension ext: String, subdirectory: String) -> String? {
        guard let fileURL = url(name: name, extension: ext, subdirectory: subdirectory) else { return nil }
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }
}
