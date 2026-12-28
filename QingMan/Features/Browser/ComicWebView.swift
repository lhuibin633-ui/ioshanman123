import SwiftUI
import WebKit

private final class WeakComicScriptProxy: NSObject, WKScriptMessageHandler {
    weak var delegate: ComicScriptBridgeDelegate?

    init(delegate: ComicScriptBridgeDelegate) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.didReceiveMessage(message)
    }
}

private protocol ComicScriptBridgeDelegate: AnyObject {
    func didReceiveMessage(_ message: WKScriptMessage)
}

/// 内置无广告浏览器核心 WKWebView（WKContentRuleList 广告拦截 + 防诱导跳转 + 漫画图片智能识别桥接）
struct ComicWebView: UIViewRepresentable {
    @ObservedObject var viewModel: BrowserViewModel
    let adBlockEnabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let controller = config.userContentController
        let proxy = WeakComicScriptProxy(delegate: context.coordinator)
        controller.add(proxy, name: "qmComicSnapshot")

        if let detectorJS = BundleResourceLoader.loadText(
            name: "ComicDetectorBridge",
            extension: "js",
            subdirectory: "WebScripts"
        ) {
            controller.addUserScript(WKUserScript(
                source: detectorJS,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            ))
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = ComicPageFetcher.mobileSafariUserAgent
        webView.scrollView.keyboardDismissMode = .onDrag

        context.coordinator.attach(webView: webView)
        context.coordinator.applyAdBlock(enabled: adBlockEnabled, to: controller)

        Task { @MainActor in
            viewModel.webView = webView
            if !viewModel.isShowingStartPage,
               !viewModel.currentURLString.isEmpty,
               let url = URL(string: viewModel.currentURLString),
               webView.url == nil {
                webView.load(URLRequest(url: url))
            }
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastAdBlockEnabled != adBlockEnabled {
            context.coordinator.applyAdBlock(enabled: adBlockEnabled, to: webView.configuration.userContentController)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "qmComicSnapshot")
        coordinator.detach()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, ComicScriptBridgeDelegate {
        private let viewModel: BrowserViewModel
        private var observations: [NSKeyValueObservation] = []
        private var compiledRuleList: WKContentRuleList?
        var lastAdBlockEnabled: Bool?

        init(viewModel: BrowserViewModel) {
            self.viewModel = viewModel
        }

        func attach(webView: WKWebView) {
            observations = [
                webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.isLoading = wv.isLoading }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.estimatedProgress = wv.estimatedProgress }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.canGoBack = wv.canGoBack }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.canGoForward = wv.canGoForward }
                },
                webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                    let title = wv.title ?? ""
                    Task { @MainActor in
                        if !title.isEmpty && self?.viewModel.isShowingStartPage == false {
                            self?.viewModel.pageTitle = title
                        }
                    }
                },
                webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                    let urlStr = wv.url?.absoluteString ?? ""
                    Task { @MainActor in
                        if !urlStr.isEmpty && urlStr != "about:blank" && self?.viewModel.isShowingStartPage == false {
                            self?.viewModel.currentURLString = urlStr
                            self?.viewModel.addressInput = urlStr
                        }
                    }
                },
            ]
        }

        func detach() {
            observations.forEach { $0.invalidate() }
            observations.removeAll()
        }

        func applyAdBlock(enabled: Bool, to controller: WKUserContentController) {
            lastAdBlockEnabled = enabled
            if !enabled {
                controller.removeAllContentRuleLists()
                return
            }
            if let existing = compiledRuleList {
                controller.removeAllContentRuleLists()
                controller.add(existing)
                return
            }
            guard let json = BundleResourceLoader.loadText(
                name: "adblock_rules",
                extension: "json",
                subdirectory: "Rules"
            ) else { return }

            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "com.qingman.adblock.v1",
                encodedContentRuleList: json
            ) { [weak self, weak controller] ruleList, _ in
                guard let self, let controller, let ruleList else { return }
                self.compiledRuleList = ruleList
                if self.lastAdBlockEnabled == true {
                    controller.removeAllContentRuleLists()
                    controller.add(ruleList)
                }
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            let url = webView.url?.absoluteString ?? ""
            Task { @MainActor in
                viewModel.didCommitNavigation(url: url)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let url = webView.url?.absoluteString ?? ""
            let title = webView.title ?? ""
            Task { @MainActor in
                viewModel.didFinishNavigation(url: url, title: title)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let scheme = (url.scheme ?? "").lowercased()
            if scheme == "http" || scheme == "https" || scheme == "about" {
                decisionHandler(.allow)
            } else {
                // 拦截诱导唤起外部 App / 广告下载的非法 scheme
                decisionHandler(.cancel)
            }
        }

        // 将弹窗与 target="_blank" 在当前标签页内打开，防止弹出广告新窗
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                let scheme = (url.scheme ?? "").lowercased()
                if scheme == "http" || scheme == "https" {
                    webView.load(URLRequest(url: url))
                }
            }
            return nil
        }

        func didReceiveMessage(_ message: WKScriptMessage) {
            guard message.name == "qmComicSnapshot",
                  let dict = message.body as? [String: Any],
                  let url = dict["url"] as? String else { return }
            let title = dict["title"] as? String ?? ""
            let ogImage = dict["ogImage"] as? String ?? ""
            let html = dict["html"] as? String ?? ""
            let rawImages = (dict["images"] as? [[String: Any]]) ?? []
            let liveImages: [DOMDetectedImage] = rawImages.compactMap { item in
                guard let imgURL = item["url"] as? String, !imgURL.isEmpty else { return nil }
                return DOMDetectedImage(
                    url: imgURL,
                    width: (item["width"] as? NSNumber)?.intValue ?? 0,
                    height: (item["height"] as? NSNumber)?.intValue ?? 0,
                    score: (item["score"] as? NSNumber)?.intValue ?? 0,
                    isCanvas: (item["isCanvas"] as? Bool) ?? false
                )
            }
            Task { @MainActor in
                viewModel.handleComicSnapshot(
                    url: url,
                    title: title,
                    ogImage: ogImage,
                    liveImages: liveImages,
                    html: html
                )
            }
        }
    }
}
