import SwiftUI

struct ComicReaderHUD: View {
    @ObservedObject var viewModel: ComicReaderViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService

    let onClose: () -> Void
    let onOpenSourceURL: (String) -> Void
    let onShowToc: () -> Void
    let onShowSettings: () -> Void
    let onShowOfflineSheet: () -> Void

    @State private var sliderValue: Double = 0
    @State private var isScrubbing: Bool = false

    private var totalPages: Int {
        max(1, viewModel.currentChapter?.pages.count ?? 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部导航栏
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 34, height: 34)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.currentChapter?.title ?? viewModel.fallbackTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let ch = viewModel.currentChapter {
                        Text("\(ch.comicTitle) · \(viewModel.currentPageIndex + 1)/\(ch.pages.count) 页")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let ch = viewModel.currentChapter, !ch.isLocalImport {
                    Button {
                        onOpenSourceURL(ch.url)
                    } label: {
                        Image(systemName: "safari")
                            .font(.system(size: 17))
                            .frame(width: 32, height: 32)
                    }
                }

                Button {
                    Task { await viewModel.toggleBookshelf() }
                } label: {
                    Image(systemName: viewModel.isInBookshelf ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17))
                        .foregroundColor(viewModel.isInBookshelf ? .qmAccent : .primary)
                        .frame(width: 32, height: 32)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)

            Spacer()

            // 底部控制面板
            VStack(spacing: 12) {
                // 页码滑动条 + 上/下一话
                HStack(spacing: 10) {
                    Button {
                        Task { await viewModel.goToPreviousChapter(settings: settingsStore.settings) }
                    } label: {
                        Text("上一话")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                    }
                    .disabled(viewModel.currentChapter?.prevURL.isEmpty ?? true)

                    Slider(
                        value: Binding(
                            get: { isScrubbing ? sliderValue : Double(viewModel.currentPageIndex) },
                            set: { val in
                                isScrubbing = true
                                sliderValue = val
                            }
                        ),
                        in: 0...Double(max(1, totalPages - 1)),
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing {
                                isScrubbing = false
                                viewModel.jumpToPage(Int(sliderValue))
                            }
                        }
                    )
                    .tint(Color.qmAccent)

                    Button {
                        Task { await viewModel.goToNextChapter(settings: settingsStore.settings) }
                    } label: {
                        Text("下一话")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                    }
                    .disabled(viewModel.currentChapter?.nextURL.isEmpty ?? true)
                }

                // 自动滚屏速度快速条（开启自动滚屏时展示）
                if viewModel.isAutoScrolling && settingsStore.settings.readingMode == .webtoonStrip {
                    HStack(spacing: 10) {
                        Image(systemName: "tortoise.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Slider(value: $settingsStore.settings.autoScrollSpeed, in: 20...240, step: 5)
                            .tint(Color.qmAccent)
                        Image(systemName: "hare.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text("\(Int(settingsStore.settings.autoScrollSpeed))")
                            .font(.caption2.monospacedDigit())
                            .frame(width: 28)
                    }
                    .padding(.horizontal, 8)
                }

                // 功能按钮行
                HStack {
                    hudActionButton(icon: "list.bullet", title: "目录", active: false, action: onShowToc)
                    Spacer()
                    hudActionButton(
                        icon: settingsStore.settings.readingMode.iconName,
                        title: settingsStore.settings.readingMode.displayName,
                        active: false
                    ) {
                        cycleReadingMode()
                    }
                    Spacer()
                    if settingsStore.settings.readingMode == .webtoonStrip {
                        hudActionButton(
                            icon: viewModel.isAutoScrolling ? "pause.circle.fill" : "arrow.down.circle",
                            title: viewModel.isAutoScrolling ? "停滚屏" : "自动滚屏",
                            active: viewModel.isAutoScrolling
                        ) {
                            viewModel.isAutoScrolling.toggle()
                        }
                        Spacer()
                    }
                    if viewModel.currentChapter?.isLocalImport != true {
                        hudActionButton(
                            icon: cacheService.progress?.isRunning == true ? "arrow.down.circle.fill" : "icloud.and.arrow.down",
                            title: "离线缓存",
                            active: cacheService.progress?.isRunning == true,
                            action: onShowOfflineSheet
                        )
                        Spacer()
                    }
                    hudActionButton(icon: "slider.horizontal.3", title: "设置", active: false, action: onShowSettings)
                }
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background(.ultraThinMaterial)
        }
    }

    private func hudActionButton(icon: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                Text(title)
                    .font(.caption2)
            }
            .foregroundColor(active ? .qmAccent : .primary)
            .frame(minWidth: 52)
        }
        .buttonStyle(.plain)
    }

    private func cycleReadingMode() {
        let all = ComicReadingMode.allCases
        if let idx = all.firstIndex(of: settingsStore.settings.readingMode) {
            let next = all[(idx + 1) % all.count]
            settingsStore.settings.readingMode = next
            if next != .webtoonStrip {
                viewModel.isAutoScrolling = false
            }
            viewModel.showToast("已切换：\(next.displayName)")
        }
    }
}
