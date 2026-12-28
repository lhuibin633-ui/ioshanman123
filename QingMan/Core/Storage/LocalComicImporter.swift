import Foundation
import ImageIO
import PDFKit
import UIKit

/// 本地高清漫画导入器：支持从 iPhone「文件 / iCloud」导入 PDF 或多张高清图片直接加入书架
public enum LocalComicImporter {
    private static var localComicsRoot: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("QingMan/LocalComics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 导入选中的文件（单个 PDF 或多张图片），保存为本地章节并写入 SQLite 书架
    public static func importFiles(urls: [URL], customTitle: String? = nil) async throws -> ComicBookRecord? {
        guard !urls.isEmpty else { return nil }

        let comicUUID = UUID().uuidString.prefix(12)
        let comicID = "local_\(comicUUID)"
        let folder = localComicsRoot.appendingPathComponent(comicID, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var savedPages: [ComicPageImage] = []
        var inferredTitle = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let sortedURLs = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        for url in sortedURLs {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer {
                if needsAccess { url.stopAccessingSecurityScopedResource() }
            }

            if inferredTitle.isEmpty {
                inferredTitle = url.deletingPathExtension().lastPathComponent
            }

            let ext = url.pathExtension.lowercased()
            if ext == "pdf" {
                let pdfPages = renderPDFPages(from: url, into: folder, startIndex: savedPages.count)
                savedPages.append(contentsOf: pdfPages)
            } else if ["jpg", "jpeg", "png", "webp", "heic", "gif", "bmp"].contains(ext) {
                let targetName = String(format: "%04d.%@", savedPages.count, ext)
                let dest = folder.appendingPathComponent(targetName)
                if let data = try? Data(contentsOf: url) {
                    try? data.write(to: dest, options: .atomic)
                    let size = imagePixelSize(from: data)
                    savedPages.append(ComicPageImage(
                        index: savedPages.count,
                        url: dest.absoluteString,
                        referer: "",
                        width: size.width,
                        height: size.height
                    ))
                }
            }
        }

        guard !savedPages.isEmpty else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }

        let title = inferredTitle.isEmpty ? "本地漫画" : inferredTitle
        let chapterURL = "local://\(comicID)/ch1"
        let chapter = ComicChapter(
            url: chapterURL,
            title: "全本（共 \(savedPages.count) 页）",
            comicTitle: title,
            coverURL: savedPages.first?.url ?? "",
            pages: savedPages,
            prevURL: "",
            nextURL: "",
            tocURL: "",
            isLocalImport: true
        )

        let record = ComicBookRecord(
            id: comicID,
            title: title,
            sourceHost: "本地导入",
            coverURL: savedPages.first?.url ?? "",
            coverReferer: "",
            tocURL: "",
            lastChapterURL: chapterURL,
            lastChapterTitle: chapter.title,
            lastPageIndex: 0,
            totalPagesInLastChapter: savedPages.count,
            isPinned: false,
            isLocal: true
        )

        await DatabaseManager.shared.saveCachedChapter(chapter, comicID: comicID)
        await DatabaseManager.shared.upsertComic(record)
        return record
    }

    private static func renderPDFPages(from pdfURL: URL, into folder: URL, startIndex: Int) -> [ComicPageImage] {
        guard let doc = PDFDocument(url: pdfURL) else { return [] }
        var out: [ComicPageImage] = []
        let pageCount = doc.pageCount
        for i in 0..<pageCount {
            guard let page = doc.page(at: i) else { continue }
            let mediaBox = page.bounds(for: .mediaBox)
            guard mediaBox.width > 0, mediaBox.height > 0 else { continue }

            // 渲染高清 1440px 宽度，保持清晰锐利
            let targetWidth: CGFloat = min(1600, max(1080, mediaBox.width * 2.2))
            let scale = targetWidth / mediaBox.width
            let renderSize = CGSize(width: round(mediaBox.width * scale), height: round(mediaBox.height * scale))

            let renderer = UIGraphicsImageRenderer(size: renderSize)
            let image = renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: renderSize))
                ctx.cgContext.translateBy(x: 0, y: renderSize.height)
                ctx.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: ctx.cgContext)
            }

            if let jpegData = image.jpegData(compressionQuality: 0.92) {
                let idx = startIndex + out.count
                let dest = folder.appendingPathComponent(String(format: "%04d.jpg", idx))
                try? jpegData.write(to: dest, options: .atomic)
                out.append(ComicPageImage(
                    index: idx,
                    url: dest.absoluteString,
                    referer: "",
                    width: Int(renderSize.width),
                    height: Int(renderSize.height)
                ))
            }
        }
        return out
    }

    private static func imagePixelSize(from data: Data) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return (w, h)
    }
}
