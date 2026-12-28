import CoreGraphics
import CryptoKit
import Foundation

/// 漫画单页图像元数据（保留原始高清地址与尺寸，无损原图加载）
public struct ComicPageImage: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(index)::\(url)" }
    public let index: Int
    public let url: String
    public let referer: String
    public let width: Int
    public let height: Int
    public let isInlineDataURL: Bool

    public init(
        index: Int,
        url: String,
        referer: String = "",
        width: Int = 0,
        height: Int = 0,
        isInlineDataURL: Bool = false
    ) {
        self.index = index
        self.url = url
        self.referer = referer
        self.width = width
        self.height = height
        self.isInlineDataURL = isInlineDataURL || url.hasPrefix("data:image/")
    }

    public var aspectRatio: CGFloat {
        guard width > 0, height > 0 else { return 0.72 }
        return max(0.08, min(6.0, CGFloat(width) / CGFloat(height)))
    }
}

/// 浏览器 JS 实时扫描到的候选图片
public struct DOMDetectedImage: Codable, Hashable, Sendable {
    public let url: String
    public let width: Int
    public let height: Int
    public let score: Int
    public let isCanvas: Bool

    public init(url: String, width: Int = 0, height: Int = 0, score: Int = 0, isCanvas: Bool = false) {
        self.url = url
        self.width = width
        self.height = height
        self.score = score
        self.isCanvas = isCanvas
    }
}

/// 一话漫画章节数据结构
public struct ComicChapter: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let title: String
    public let comicTitle: String
    public let coverURL: String
    public let pages: [ComicPageImage]
    public let prevURL: String
    public let nextURL: String
    public let tocURL: String
    public let isLocalImport: Bool

    public init(
        url: String,
        title: String,
        comicTitle: String,
        coverURL: String = "",
        pages: [ComicPageImage],
        prevURL: String = "",
        nextURL: String = "",
        tocURL: String = "",
        isLocalImport: Bool = false
    ) {
        self.url = url
        self.title = title
        self.comicTitle = comicTitle
        self.coverURL = coverURL.isEmpty ? (pages.first?.url ?? "") : coverURL
        self.pages = pages
        self.prevURL = prevURL
        self.nextURL = nextURL
        self.tocURL = tocURL
        self.isLocalImport = isLocalImport
    }

    public static func normalizeURLKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("local://") { return trimmed }
        guard var comp = URLComponents(string: trimmed) else { return trimmed }
        comp.fragment = nil
        comp.scheme = comp.scheme?.lowercased()
        comp.host = comp.host?.lowercased()
        if comp.path.count > 1 && comp.path.hasSuffix("/") {
            comp.path.removeLast()
        }
        return comp.string ?? trimmed
    }

    public static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func makeComicID(tocURL: String, chapterURL: String, comicTitle: String) -> String {
        if let normToc = normalizeURLKey(tocURL), !normToc.isEmpty {
            return "toc_" + String(sha256Hex(normToc).prefix(16))
        }
        let host = URL(string: chapterURL)?.host?.lowercased() ?? "local"
        let cleanTitle = comicTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            return "comic_" + String(sha256Hex("\(host)|\(cleanTitle)").prefix(16))
        }
        let key = normalizeURLKey(chapterURL) ?? chapterURL
        return "url_" + String(sha256Hex(key).prefix(16))
    }
}

/// 目录中的单个话数条目
public struct ComicTocItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url }
    public let title: String
    public let url: String
    public let index: Int

    public init(title: String, url: String, index: Int) {
        self.title = title
        self.url = url
        self.index = index
    }
}

/// 书架漫画条目
public struct ComicBookRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var sourceHost: String
    public var coverURL: String
    public var coverReferer: String
    public var tocURL: String
    public var lastChapterURL: String
    public var lastChapterTitle: String
    public var lastPageIndex: Int
    public var totalPagesInLastChapter: Int
    public var isPinned: Bool
    public var isLocal: Bool
    public var updatedAt: Date
    public var createdAt: Date

    public init(
        id: String,
        title: String,
        sourceHost: String,
        coverURL: String,
        coverReferer: String = "",
        tocURL: String,
        lastChapterURL: String,
        lastChapterTitle: String,
        lastPageIndex: Int = 0,
        totalPagesInLastChapter: Int = 0,
        isPinned: Bool = false,
        isLocal: Bool = false,
        updatedAt: Date = Date(),
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.sourceHost = sourceHost
        self.coverURL = coverURL
        self.coverReferer = coverReferer
        self.tocURL = tocURL
        self.lastChapterURL = lastChapterURL
        self.lastChapterTitle = lastChapterTitle
        self.lastPageIndex = lastPageIndex
        self.totalPagesInLastChapter = totalPagesInLastChapter
        self.isPinned = isPinned
        self.isLocal = isLocal
        self.updatedAt = updatedAt
        self.createdAt = createdAt
    }
}

/// 阅读进度记录
public struct ComicProgressRecord: Codable, Hashable, Sendable {
    public let chapterURL: String
    public let comicID: String
    public let pageIndex: Int
    public let scrollOffsetY: Double
    public let updatedAt: Date

    public init(chapterURL: String, comicID: String, pageIndex: Int, scrollOffsetY: Double, updatedAt: Date = Date()) {
        self.chapterURL = chapterURL
        self.comicID = comicID
        self.pageIndex = pageIndex
        self.scrollOffsetY = scrollOffsetY
        self.updatedAt = updatedAt
    }
}

/// 浏览器书签
public struct BookmarkItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var url: String
    public var isQuickLink: Bool
    public var createdAt: Date

    public init(id: String = UUID().uuidString, title: String, url: String, isQuickLink: Bool = false, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.url = url
        self.isQuickLink = isQuickLink
        self.createdAt = createdAt
    }
}

/// 浏览历史
public struct BrowsingHistoryItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let title: String
    public let visitedAt: Date

    public init(url: String, title: String, visitedAt: Date = Date()) {
        self.url = url
        self.title = title
        self.visitedAt = visitedAt
    }
}
