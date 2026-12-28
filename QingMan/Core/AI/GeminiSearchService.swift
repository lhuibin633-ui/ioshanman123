import Foundation

/// Gemini 联网搜索返回的网页来源卡片
public struct AISearchWebSource: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url }
    public let title: String
    public let url: String

    public var host: String {
        URL(string: url)?.host ?? url
    }

    public init(title: String, url: String) {
        self.title = title.isEmpty ? (URL(string: url)?.host ?? url) : title
        self.url = url
    }
}

/// AI 找漫对话消息
public struct AIChatMessage: Identifiable, Hashable, Sendable {
    public enum Role: String, Sendable {
        case user
        case assistant
        case error
    }

    public let id: UUID
    public let role: Role
    public let text: String
    public let sources: [AISearchWebSource]
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        sources: [AISearchWebSource] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.sources = sources
        self.createdAt = createdAt
    }
}

public enum GeminiServiceError: LocalizedError, Sendable {
    case missingAPIKey
    case invalidEndpoint
    case apiError(Int, String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "请先点击右上角「配置」填入你的 Gemini API Key，或直接点击下方「浏览器打开 Gemini」使用网页版。"
        case .invalidEndpoint:
            return "Gemini API 地址格式无效，请检查设置中的接口地址。"
        case .apiError(let code, let message):
            return "Gemini 接口返回错误（HTTP \(code)）：\(message)"
        case .emptyResponse:
            return "Gemini 未返回有效内容，请稍后重试。"
        }
    }
}

/// 调用官方 Gemini API（支持 Google Search Grounding 实时联网查韩漫信息与网页链接）
public final class GeminiSearchService: @unchecked Sendable {
    public static let shared = GeminiSearchService()

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 35
            config.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: config)
        }
    }

    public func searchManhwa(
        query: String,
        history: [AIChatMessage],
        apiKey: String,
        model: GeminiModelOption,
        baseURL: String,
        useGoogleSearch: Bool
    ) async throws -> (text: String, sources: [AISearchWebSource]) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw GeminiServiceError.missingAPIKey
        }

        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedKey = trimmedKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmedKey
        guard let url = URL(string: "\(cleanBase)/v1beta/models/\(model.rawValue):generateContent?key=\(encodedKey)") else {
            throw GeminiServiceError.invalidEndpoint
        }

        var contents: [[String: Any]] = []
        // 携带最近 4 条历史保持上下文连贯
        for msg in history.suffix(4) where msg.role != .error {
            contents.append([
                "role": msg.role == .user ? "user" : "model",
                "parts": [["text": msg.text]],
            ])
        }
        contents.append([
            "role": "user",
            "parts": [["text": query]],
        ])

        var payload: [String: Any] = [
            "systemInstruction": [
                "parts": [[
                    "text": """
                    你是「轻漫」App 内置的韩漫检索与阅读助手。
                    1. 请用简洁清晰的简体中文回答用户关于韩漫（Webtoon / Manhwa）的搜索、推荐、剧情简介、别名（中文/韩文/英文）及连载状态查询。
                    2. 开启联网搜索时，请给出官方或公开可访问的网页链接（优先正版连载平台、百科目录、开放阅读页），方便用户在 App 内置浏览器中直接打开。
                    3. 回复保持条理清晰，列出作品名、韩文原名、题材标签、连载状态与简介。
                    """
                ]]
            ],
            "contents": contents,
            "generationConfig": [
                "temperature": 0.6,
                "maxOutputTokens": 2048,
            ],
        ]

        if useGoogleSearch {
            payload["tools"] = [
                ["google_search": [String: Any]()]
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(statusCode) {
            let errMsg = Self.parseErrorMessage(from: data) ?? "请检查 API Key、网络代理或模型权限"
            throw GeminiServiceError.apiError(statusCode, errMsg)
        }

        return try Self.parseGenerateContentResponse(data: data)
    }

    public static func parseErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let err = obj["error"] as? [String: Any],
              let message = err["message"] as? String else {
            return nil
        }
        return message
    }

    /// 解析 Gemini generateContent 响应，同时提取正文与 Google Search Grounding 网页卡片
    public static func parseGenerateContentResponse(data: Data) throws -> (text: String, sources: [AISearchWebSource]) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first else {
            throw GeminiServiceError.emptyResponse
        }

        var textParts: [String] = []
        if let content = first["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            for part in parts {
                if let t = part["text"] as? String, !t.isEmpty {
                    textParts.append(t)
                }
            }
        }
        let fullText = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty else {
            throw GeminiServiceError.emptyResponse
        }

        var sources: [AISearchWebSource] = []
        var seenURLs = Set<String>()

        // 1. 提取 Google Search Grounding 元数据中的网页结果
        if let grounding = first["groundingMetadata"] as? [String: Any],
           let chunks = grounding["groundingChunks"] as? [[String: Any]] {
            for chunk in chunks {
                if let web = chunk["web"] as? [String: Any],
                   let uri = web["uri"] as? String,
                   !uri.isEmpty,
                   !seenURLs.contains(uri) {
                    let title = (web["title"] as? String) ?? ""
                    seenURLs.insert(uri)
                    sources.append(AISearchWebSource(title: title, url: uri))
                }
            }
        }

        // 2. 补充提取回答正文中的 http/https 链接
        for extracted in extractInlineURLs(from: fullText) {
            if !seenURLs.contains(extracted.url) {
                seenURLs.insert(extracted.url)
                sources.append(extracted)
            }
        }

        return (fullText, sources)
    }

    public static func extractInlineURLs(from text: String) -> [AISearchWebSource] {
        var result: [AISearchWebSource] = []
        var seen = Set<String>()

        // 先匹配 Markdown [标题](https://...)
        if let mdRegex = try? NSRegularExpression(pattern: "\\[([^\\]]{1,80})\\]\\((https?://[^\\s\\)]+)\\)") {
            let range = NSRange(text.startIndex..., in: text)
            for match in mdRegex.matches(in: text, range: range) {
                if let titleRange = Range(match.range(at: 1), in: text),
                   let urlRange = Range(match.range(at: 2), in: text) {
                    let urlStr = String(text[urlRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)]}>"))
                    if !seen.contains(urlStr) {
                        seen.insert(urlStr)
                        result.append(AISearchWebSource(title: String(text[titleRange]), url: urlStr))
                    }
                }
            }
        }

        // 再匹配裸 URL
        if let urlRegex = try? NSRegularExpression(pattern: "https?://[^\\s\\)\\]>\"'，。！？；：]+") {
            let range = NSRange(text.startIndex..., in: text)
            for match in urlRegex.matches(in: text, range: range) {
                if let r = Range(match.range, in: text) {
                    let urlStr = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)]}>"))
                    if !seen.contains(urlStr) {
                        seen.insert(urlStr)
                        result.append(AISearchWebSource(title: URL(string: urlStr)?.host ?? urlStr, url: urlStr))
                    }
                }
            }
        }

        return result
    }
}
