import SwiftUI
import UIKit

/// 阅读排版模式
public enum ComicReadingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case webtoonStrip = "webtoon"   // 韩漫条漫无缝上下滚动（默认）
    case pagedLTR = "paged_ltr"     // 左到右翻页
    case pagedRTL = "paged_rtl"     // 右到左翻页（日漫风）

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .webtoonStrip: return "条漫无缝"
        case .pagedLTR: return "左右翻页"
        case .pagedRTL: return "日漫右翻"
        }
    }

    public var iconName: String {
        switch self {
        case .webtoonStrip: return "rectangle.grid.1x2.fill"
        case .pagedLTR: return "book.pages.fill"
        case .pagedRTL: return "arrow.left.to.line"
        }
    }
}

/// 阅读器背景主题
public enum ComicCanvasTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case oledBlack = "oled"
    case charcoal = "charcoal"
    case softLight = "light"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .oledBlack: return "OLED纯黑"
        case .charcoal: return "暗夜深灰"
        case .softLight: return "明亮纯白"
        }
    }

    public var backgroundColor: Color {
        switch self {
        case .oledBlack: return Color(hex: 0x000000)
        case .charcoal: return Color(hex: 0x16171E)
        case .softLight: return Color(hex: 0xF6F6FA)
        }
    }

    public var uiBackgroundColor: UIColor {
        switch self {
        case .oledBlack: return UIColor.black
        case .charcoal: return UIColor(red: 0.086, green: 0.090, blue: 0.118, alpha: 1)
        case .softLight: return UIColor(red: 0.965, green: 0.965, blue: 0.980, alpha: 1)
        }
    }

    public var foregroundColor: Color {
        switch self {
        case .oledBlack, .charcoal: return Color(hex: 0xF2F3F8)
        case .softLight: return Color(hex: 0x1A1B24)
        }
    }
}

/// 搜索引擎选项
public enum SearchEngineOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case google
    case bing
    case duckduckgo
    case baidu

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .google: return "Google"
        case .bing: return "必应"
        case .duckduckgo: return "DuckDuckGo"
        case .baidu: return "百度"
        }
    }

    public func searchURL(for query: String) -> String {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        switch self {
        case .google: return "https://www.google.com/search?q=\(encoded)"
        case .bing: return "https://www.bing.com/search?q=\(encoded)"
        case .duckduckgo: return "https://duckduckgo.com/?q=\(encoded)"
        case .baidu: return "https://www.baidu.com/s?wd=\(encoded)"
        }
    }
}

/// Gemini 可选模型
public enum GeminiModelOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case flash25 = "gemini-2.5-flash"
    case pro25 = "gemini-2.5-pro"
    case flash20 = "gemini-2.0-flash"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flash25: return "Gemini 2.5 Flash（快速联网）"
        case .pro25: return "Gemini 2.5 Pro（深度检索）"
        case .flash20: return "Gemini 2.0 Flash（稳定兼容）"
        }
    }
}

/// 阅读器与全局配置
public struct ComicReaderSettings: Codable, Equatable, Sendable {
    public var readingMode: ComicReadingMode = .webtoonStrip
    public var canvasTheme: ComicCanvasTheme = .oledBlack
    public var panelSpacing: Double = 0                // 条漫分镜间距（0 = 真正无缝衔接）
    public var horizontalInsetPercent: Double = 0      // 0% = 铺满屏幕宽度，最高 15%
    public var brightnessLevel: Double = 1.0           // 深夜柔和压暗遮罩 0.35...1.0
    public var autoScrollSpeed: Double = 65            // pt/s（20...260）
    public var keepScreenAwake: Bool = true
    public var showBottomStatusBar: Bool = true
    public var seamlessNextChapter: Bool = true        // 条漫滚到底部自动连播下一话
    public var preloadAheadChapters: Int = 1           // 后台预加载后续话数
    public var adBlockEnabled: Bool = true
    public var searchEngine: SearchEngineOption = .google
    public var geminiModel: GeminiModelOption = .flash25
    public var geminiBaseURL: String = "https://generativelanguage.googleapis.com"
    public var geminiUseGoogleSearch: Bool = true      // 开启 Google Search Grounding 实时联网搜索
    public var customBlockedImagePatterns: [String] = [] // 用户自定义屏蔽广告图片正则/域名

    public init() {}
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static let qmAccent = Color(hex: 0xF43F6F)         // 玫瑰紫红主题色
    static let qmAccentSecondary = Color(hex: 0x7C4CF6) // 极光紫辅助色
}
