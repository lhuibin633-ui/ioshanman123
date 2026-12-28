import Foundation
import SwiftSoup

/// 漫画目录页话数列表提取器（兼容中/韩/英常见漫画目录结构）
public enum ComicTocExtractor {
    private static let tocContainerSelectors = [
        "#chapter-list", ".chapter-list", ".chapters-list", ".episode-list",
        ".episode_lst", ".listing-chapters_wrap", ".wp-manga-chapter",
        ".detail-list-select", "#detail-list-select", ".comic-chapters",
        ".chapter_list", ".list_chapters", "ul.list", "ol.list",
    ]

    private static let episodePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: "(第\\s*[0-9一二三四五六七八九十百千两]+\\s*[话話章回卷节節]|ep\\.?\\s*\\d+|episode\\s*\\d+|ch\\.?\\s*\\d+|chapter\\s*\\d+|\\d+\\s*화|\\b[0-9]{1,4}\\s*(话|話|章|화)\\b)",
        options: [.caseInsensitive]
    )

    public static func extractToc(fromHTML html: String, baseURL: String) -> [ComicTocItem] {
        guard let doc = try? SwiftSoup.parse(html, baseURL) else { return [] }

        var bestList: [ComicTocItem] = []

        // 1. 优先常见目录容器
        for sel in tocContainerSelectors {
            guard let containers = try? doc.select(sel).array(), !containers.isEmpty else { continue }
            for container in containers {
                let items = extractAnchors(from: container, baseURL: baseURL, requireEpisodePattern: false)
                if items.count > bestList.count {
                    bestList = items
                }
            }
        }

        // 2. 回退全页按话数特征正则匹配
        if bestList.count < 3 {
            let fallback = extractAnchors(from: doc, baseURL: baseURL, requireEpisodePattern: true)
            if fallback.count > bestList.count {
                bestList = fallback
            }
        }

        return normalizeChronologicalOrder(bestList)
    }

    private static func extractAnchors(
        from root: Element,
        baseURL: String,
        requireEpisodePattern: Bool
    ) -> [ComicTocItem] {
        let anchors = (try? root.select("a[href]").array()) ?? []
        var seen = Set<String>()
        var items: [ComicTocItem] = []
        let baseHost = URL(string: baseURL)?.host?.lowercased()

        for a in anchors {
            guard let href = try? a.attr("href"),
                  let abs = ComicExtractor.resolveURL(href, baseURL: baseURL),
                  let resolvedURL = URL(string: abs),
                  let scheme = resolvedURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }

            // 过滤跨站外链广告
            if let baseHost, let targetHost = resolvedURL.host?.lowercased(),
               !targetHost.hasSuffix(baseHost) && !baseHost.hasSuffix(targetHost) {
                continue
            }

            let title = ((try? a.text()) ?? "")
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 90 else { continue }

            if requireEpisodePattern && !looksLikeEpisodeTitle(title) {
                continue
            }

            let key = ComicChapter.normalizeURLKey(abs) ?? abs
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            items.append(ComicTocItem(title: title, url: abs, index: items.count))
        }
        return items
    }

    public static func looksLikeEpisodeTitle(_ title: String) -> Bool {
        guard let episodePattern else { return false }
        let range = NSRange(title.startIndex..., in: title)
        return episodePattern.firstMatch(in: title, range: range) != nil
    }

    /// 很多韩漫站目录默认按「最新话在最前」倒序展示；若首话序号明显大于末话序号则自动整理为正序
    private static func normalizeChronologicalOrder(_ items: [ComicTocItem]) -> [ComicTocItem] {
        guard items.count >= 3 else { return items }
        let firstNum = firstNumber(in: items.first?.title ?? "")
        let lastNum = firstNumber(in: items.last?.title ?? "")
        let ordered: [ComicTocItem]
        if let f = firstNum, let l = lastNum, f > l {
            ordered = items.reversed()
        } else {
            ordered = items
        }
        return ordered.enumerated().map { idx, item in
            ComicTocItem(title: item.title, url: item.url, index: idx)
        }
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
