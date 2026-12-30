import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @EnvironmentObject private var cacheService: OfflineCacheService
    @ObservedObject var viewModel: BookshelfViewModel

    let onOpenComic: (ComicBookRecord) -> Void
    let onOpenInBrowser: (String) -> Void
    let onSwitchToAISearch: () -> Void
    let onSwitchToBrowser: () -> Void

    @State private var showFileImporter = false
    @State private var diskCacheLabel = ""

    private let columns = [
        GridItem(.flexible(), spacing: 14, alignment: .top),
        GridItem(.flexible(), spacing: 14, alignment: .top),
        GridItem(.flexible(), spacing: 14, alignment: .top),
    ]

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Group {
                    if viewModel.comics.isEmpty {
                        emptyBookshelfView
                    } else {
                        ScrollView {
                            VStack(spacing: 14) {
                                if let prog = cacheService.progress, prog.isRunning {
                                    activeCacheBanner(prog)
                                }

                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(viewModel.filteredComics) { comic in
                                        comicCard(comic)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                                .padding(.bottom, 24)
                            }
                        }
                        .searchable(text: $viewModel.searchText, prompt: "搜索书架中的韩漫")
                    }
                }
                .background(Color(.systemGroupedBackground))

                if let msg = viewModel.statusMessage {
                    Text(msg)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.8))
                        .clipShape(Capsule())
                        .padding(.bottom, 16)
                }
            }
            .navigationTitle("书架")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("导入本地", systemImage: "folder.badge.plus")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            onSwitchToAISearch()
                        } label: {
                            Label("Gemini AI 找漫", systemImage: "sparkles")
                        }
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("导入本地 PDF / 高清图包", systemImage: "doc.badge.plus")
                        }
                        Divider()
                        Button(role: .destructive) {
                            ComicImageLoader.shared.clearTemporaryCache()
                            refreshDiskCacheSize()
                            viewModel.showToast("已清理临时图片缓存")
                        } label: {
                            Label("清理图片缓存 (\(diskCacheLabel))", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .image],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task {
                        await viewModel.importLocalFiles(urls: urls)
                    }
                }
            }
            .onAppear {
                refreshDiskCacheSize()
            }
        }
    }

    private func activeCacheBanner(_ prog: OfflineCacheProgress) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(Color.qmAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(prog.comicTitle) · \(prog.statusMessage)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text("进度：\(prog.completedChapters)/\(prog.totalChapters) 话（本话图片 \(prog.downloadedImages)/\(prog.totalImagesInCurrent)）")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("取消") {
                cacheService.cancel()
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(.red)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func comicCard(_ comic: ComicBookRecord) -> some View {
        let cachedCount = viewModel.cachedCounts[comic.id] ?? 0
        return Button {
            onOpenComic(comic)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .aspectRatio(0.72, contentMode: .fit)
                        .overlay {
                            ComicAsyncThumbView(urlString: comic.coverURL, referer: comic.coverReferer)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)

                    HStack(spacing: 4) {
                        if comic.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(4)
                                .background(Color.qmAccent)
                                .clipShape(Circle())
                        }
                        if comic.isLocal {
                            Text("本地")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.85))
                                .clipShape(Capsule())
                        } else if cachedCount > 0 {
                            Text("\(cachedCount)话缓存")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.68))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(6)
                }

                Text(comic.title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(comic.lastChapterTitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                Task { await viewModel.togglePin(comic) }
            } label: {
                Label(comic.isPinned ? "取消置顶" : "置顶漫画", systemImage: comic.isPinned ? "pin.slash" : "pin")
            }

            if !comic.isLocal {
                Button {
                    onOpenInBrowser(comic.lastChapterURL)
                } label: {
                    Label("在浏览器打开原网页", systemImage: "safari")
                }

                Button {
                    Task { await viewModel.clearCache(for: comic) }
                } label: {
                    Label("清理本书离线缓存", systemImage: "trash.slash")
                }
            }

            Divider()

            Button(role: .destructive) {
                Task { await viewModel.delete(comic) }
            } label: {
                Label("从书架移除", systemImage: "trash")
            }
        }
    }

    private var emptyBookshelfView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Color.qmAccent.opacity(0.14))
                    .frame(width: 82, height: 82)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 34))
                    .foregroundColor(.qmAccent)
            }
            Text("书架还是空的")
                .font(.title3.bold())
            Text("你可以用内置 Gemini AI 联网找漫、在无广告浏览器打开漫画页一键提取高清原图，或导入本地高清 PDF / 图片。")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)

            HStack(spacing: 12) {
                Button {
                    onSwitchToAISearch()
                } label: {
                    Label("Gemini 找漫", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.qmAccent)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }

                Button {
                    onSwitchToBrowser()
                } label: {
                    Label("打开浏览器", systemImage: "safari")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground))
                        .foregroundColor(.primary)
                        .clipShape(Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func refreshDiskCacheSize() {
        let bytes = ComicImageLoader.shared.totalDiskCacheSizeBytes()
        diskCacheLabel = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
