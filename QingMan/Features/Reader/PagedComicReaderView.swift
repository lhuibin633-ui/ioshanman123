import SwiftUI
import UIKit

/// 左右/日漫右翻 单页阅读器（支持双指/双击缩放与点击左右边缘翻页）
struct PagedComicReaderView: View {
    let chapter: ComicChapter
    let isRTL: Bool
    let canvasTheme: ComicCanvasTheme
    @Binding var currentPageIndex: Int

    let onTapToggleHUD: () -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPrevChapter: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                canvasTheme.backgroundColor.ignoresSafeArea()

                TabView(selection: $currentPageIndex) {
                    ForEach(chapter.pages) { page in
                        SinglePagedComicView(
                            page: page,
                            chapterReferer: chapter.url,
                            onTapRegion: { locationX in
                                handleTap(atX: locationX, width: geo.size.width)
                            }
                        )
                        .tag(page.index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
            }
        }
    }

    private func handleTap(atX x: CGFloat, width: CGFloat) {
        let ratio = x / max(1, width)
        if ratio > 0.30 && ratio < 0.70 {
            onTapToggleHUD()
            return
        }
        let goForward = isRTL ? (ratio <= 0.30) : (ratio >= 0.70)
        if goForward {
            if currentPageIndex + 1 < chapter.pages.count {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPageIndex += 1
                }
            } else {
                onRequestNextChapter()
            }
        } else {
            if currentPageIndex > 0 {
                withAnimation(.easeInOut(duration: 0.2)) {
                    currentPageIndex -= 1
                }
            } else {
                onRequestPrevChapter()
            }
        }
    }
}

private struct SinglePagedComicView: View {
    let page: ComicPageImage
    let chapterReferer: String
    let onTapRegion: (CGFloat) -> Void

    @State private var uiImage: UIImage?
    @State private var failed = false
    @State private var scale: CGFloat = 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let uiImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    scale = max(1.0, min(3.5, val))
                                }
                                .onEnded { _ in
                                    if scale < 1.05 {
                                        withAnimation(.spring()) { scale = 1.0 }
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring()) {
                                scale = scale > 1.2 ? 1.0 : 2.2
                            }
                        }
                        .onTapGesture { location in
                            onTapRegion(location.x)
                        }
                } else if failed {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                            .foregroundColor(.secondary)
                        Button("第 \(page.index + 1) 页加载失败 · 点此重试") {
                            Task { await load(force: true) }
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.qmAccent)
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("P\(page.index + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        onTapRegion(location.x)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task(id: page.id) {
            await load(force: false)
        }
    }

    private func load(force: Bool) async {
        failed = false
        let ref = page.referer.isEmpty ? chapterReferer : page.referer
        let img = await ComicImageLoader.shared.loadImage(urlString: page.url, referer: ref, forceReload: force)
        if let img {
            uiImage = img
        } else {
            failed = true
        }
    }
}
