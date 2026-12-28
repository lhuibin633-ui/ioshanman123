import SwiftUI

struct ComicOfflineDownloadSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService
    @ObservedObject var viewModel: ComicReaderViewModel

    @State private var cachedCount: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                if let prog = cacheService.progress, prog.comicID == viewModel.comicID {
                    Section("当前离线任务") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(prog.statusMessage)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(prog.completedChapters)/\(prog.totalChapters) 话")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            ProgressView(
                                value: Double(prog.completedChapters),
                                total: Double(max(1, prog.totalChapters))
                            )
                            .tint(Color.qmAccent)

                            if prog.isRunning && prog.totalImagesInCurrent > 0 {
                                Text("本话高清原图下载：\(prog.downloadedImages)/\(prog.totalImagesInCurrent) 张")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)

                        if prog.isRunning {
                            Button("取消下载", role: .destructive) {
                                cacheService.cancel()
                            }
                        }
                    }
                }

                Section {
                    if let ch = viewModel.currentChapter {
                        Button {
                            startCache(chapter: ch, count: 1)
                        } label: {
                            Label("缓存本话全部高清原图", systemImage: "arrow.down.doc")
                        }
                        Button {
                            startCache(chapter: ch, count: 10)
                        } label: {
                            Label("批量缓存后续 10 话（无网畅读）", systemImage: "icloud.and.arrow.down")
                        }
                        Button {
                            startCache(chapter: ch, count: 30)
                        } label: {
                            Label("批量缓存后续 30 话", systemImage: "tray.and.arrow.down.fill")
                        }
                    }
                } header: {
                    Text("离线缓存操作")
                } footer: {
                    Text("已缓存 \(cachedCount) 话。离线下载会保存无压缩高清图片到本地存储，地铁和飞行模式可直接流畅阅读。")
                }

                Section {
                    Button("清理本书离线缓存", role: .destructive) {
                        Task {
                            await DatabaseManager.shared.clearCachedChapters(comicID: viewModel.comicID)
                            cachedCount = await DatabaseManager.shared.cachedChapterCount(comicID: viewModel.comicID)
                            viewModel.cachedChapterURLs = await DatabaseManager.shared.cachedChapterURLs(comicID: viewModel.comicID)
                        }
                    }
                }
            }
            .navigationTitle("离线高清缓存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                cachedCount = await DatabaseManager.shared.cachedChapterCount(comicID: viewModel.comicID)
            }
        }
    }

    private func startCache(chapter: ComicChapter, count: Int) {
        cacheService.cacheUpcomingChapters(
            comicID: viewModel.comicID,
            comicTitle: chapter.comicTitle.isEmpty ? viewModel.fallbackTitle : chapter.comicTitle,
            startingChapter: chapter,
            count: count,
            customBlockedPatterns: settingsStore.settings.customBlockedImagePatterns
        )
    }
}
