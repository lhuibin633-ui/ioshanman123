import Foundation
import ImageIO
import UIKit

/// 原画高清漫画图片加载器：
/// - 同步 WKWebView Cookie + 精确 Referer 防盗链头
/// - 支持原图无压缩解码（Retina 3x 高清，同时防止超长韩漫 OOM）
/// - 三级缓存：内存 NSCache -> 永久离线目录 -> 磁盘临时缓存
public final class ComicImageLoader: @unchecked Sendable {
    public static let shared = ComicImageLoader()

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 45
        cache.totalCostLimit = 180 * 1024 * 1024 // 180 MB 内存上限，保障长条漫不闪退
        return cache
    }()

    private let session: URLSession
    private let tempCacheDir: URL
    private let offlineImageDir: URL
    private let inflightLock = NSLock()
    private var inflightTasks: [String: Task<UIImage?, Never>] = [:]

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = nil // 使用我们自己的磁盘缓存，避免重复占空间
        self.session = URLSession(configuration: config)

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.tempCacheDir = caches.appendingPathComponent("QingManImageCache", isDirectory: true)

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.offlineImageDir = appSupport.appendingPathComponent("QingMan/OfflineImages", isDirectory: true)

        try? FileManager.default.createDirectory(at: tempCacheDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: offlineImageDir, withIntermediateDirectories: true)
    }

    private func cacheKey(for urlString: String) -> String {
        ComicChapter.sha256Hex(urlString)
    }

    public func offlineFileURL(for urlString: String) -> URL {
        offlineImageDir.appendingPathComponent(cacheKey(for: urlString) + ".img")
    }

    private func tempFileURL(for urlString: String) -> URL {
        tempCacheDir.appendingPathComponent(cacheKey(for: urlString) + ".img")
    }

    /// 获取原画高清图片（自动查内存、离线盘、临时盘或网络下载）
    public func loadImage(urlString: String, referer: String, forceReload: Bool = false) async -> UIImage? {
        guard !urlString.isEmpty else { return nil }

        // 1. 内联 Base64 Data URL（如 Canvas 漫画帧）
        if urlString.hasPrefix("data:image/") {
            if let cached = memoryCache.object(forKey: urlString as NSString) {
                return cached
            }
            if let comma = urlString.firstIndex(of: ",") {
                let b64 = String(urlString[urlString.index(after: comma)...])
                if let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                   let img = Self.decodeHighResImage(from: data) {
                    storeInMemory(img, key: urlString)
                    return img
                }
            }
            return nil
        }

        // 2. 本地导入图片文件
        if urlString.hasPrefix("file://"), let fileURL = URL(string: urlString) {
            if let cached = memoryCache.object(forKey: urlString as NSString) {
                return cached
            }
            if let data = try? Data(contentsOf: fileURL),
               let img = Self.decodeHighResImage(from: data) {
                storeInMemory(img, key: urlString)
                return img
            }
            return nil
        }

        let key = cacheKey(for: urlString)
        if !forceReload, let cached = memoryCache.object(forKey: key as NSString) {
            return cached
        }

        // 合并并发重复请求
        if !forceReload, let existing = existingTask(for: key) {
            return await existing.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            defer { self.removeTask(for: key) }

            // 查离线永久目录 & 临时缓存目录
            if !forceReload {
                let offlineURL = self.offlineFileURL(for: urlString)
                if FileManager.default.fileExists(atPath: offlineURL.path),
                   let data = try? Data(contentsOf: offlineURL),
                   let img = Self.decodeHighResImage(from: data) {
                    self.storeInMemory(img, key: key)
                    return img
                }

                let tempURL = self.tempFileURL(for: urlString)
                if FileManager.default.fileExists(atPath: tempURL.path),
                   let data = try? Data(contentsOf: tempURL),
                   let img = Self.decodeHighResImage(from: data) {
                    self.storeInMemory(img, key: key)
                    return img
                }
            }

            // 网络下载原图（最多重试 2 次）
            guard let rawData = await self.downloadImageData(urlString: urlString, referer: referer, retries: 2),
                  let img = Self.decodeHighResImage(from: rawData) else {
                return nil
            }

            try? rawData.write(to: self.tempFileURL(for: urlString), options: .atomic)
            self.storeInMemory(img, key: key)
            return img
        }

        setTask(task, for: key)
        return await task.value
    }

    /// 离线持久化下载（写入 Application Support/QingMan/OfflineImages）
    @discardableResult
    public func cacheOfflineImage(urlString: String, referer: String) async -> Bool {
        guard !urlString.isEmpty else { return false }
        if urlString.hasPrefix("file://") || urlString.hasPrefix("data:image/") {
            return true
        }
        let target = offlineFileURL(for: urlString)
        if FileManager.default.fileExists(atPath: target.path) {
            return true
        }
        let temp = tempFileURL(for: urlString)
        if FileManager.default.fileExists(atPath: temp.path) {
            try? FileManager.default.copyItem(at: temp, to: target)
            return true
        }
        guard let data = await downloadImageData(urlString: urlString, referer: referer, retries: 2),
              Self.isValidImageData(data) else {
            return false
        }
        do {
            try data.write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// 后台预加载即将看到的几张高清漫画图
    public func prefetch(pages: [ComicPageImage], from startIndex: Int, count: Int = 5) {
        guard !pages.isEmpty, startIndex >= 0, startIndex < pages.count else { return }
        let endIndex = min(pages.count, startIndex + count)
        let slice = Array(pages[startIndex..<endIndex])
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            for page in slice {
                _ = await self.loadImage(urlString: page.url, referer: page.referer)
            }
        }
    }

    public func clearTemporaryCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: tempCacheDir)
        try? FileManager.default.createDirectory(at: tempCacheDir, withIntermediateDirectories: true)
    }

    public func clearOfflineImages(for pages: [ComicPageImage]) {
        for page in pages {
            let file = offlineFileURL(for: page.url)
            try? FileManager.default.removeItem(at: file)
        }
    }

    public func totalDiskCacheSizeBytes() -> Int64 {
        Self.directorySize(at: tempCacheDir) + Self.directorySize(at: offlineImageDir)
    }

    private static func directorySize(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private func downloadImageData(urlString: String, referer: String, retries: Int) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        for attempt in 0...retries {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue(ComicPageFetcher.mobileSafariUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            if !referer.isEmpty {
                request.setValue(referer, forHTTPHeaderField: "Referer")
            }
            if let cookies = await ComicPageFetcher.shared.cookieHeader(for: url) {
                request.setValue(cookies, forHTTPHeaderField: "Cookie")
            }

            if let (data, response) = try? await session.data(for: request),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               !data.isEmpty,
               Self.isValidImageData(data) {
                return data
            }

            if attempt < retries {
                try? await Task.sleep(nanoseconds: UInt64((attempt + 1) * 400_000_000))
            }
        }
        return nil
    }

    private static func isValidImageData(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    /// 原图高清解码：保留完整原图清晰度（仅在超高长图超过 GPU 纹理极限 > 14000px 时做安全约束）
    public static func decodeHighResImage(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let pixelHeight = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let maxSide = max(pixelWidth, pixelHeight)

        if maxSide > 10000 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 8192,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }

        let decodeOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let cg = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)
    }

    private func storeInMemory(_ image: UIImage, key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memoryCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }

    private func existingTask(for key: String) -> Task<UIImage?, Never>? {
        inflightLock.lock()
        defer { inflightLock.unlock() }
        return inflightTasks[key]
    }

    private func setTask(_ task: Task<UIImage?, Never>, for key: String) {
        inflightLock.lock()
        defer { inflightLock.unlock() }
        inflightTasks[key] = task
    }

    private func removeTask(for key: String) {
        inflightLock.lock()
        defer { inflightLock.unlock() }
        inflightTasks.removeValue(forKey: key)
    }
}
