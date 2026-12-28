import SwiftUI

struct ComicTocDrawerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: ComicReaderViewModel
    let onSelectChapter: (ComicTocItem) -> Void

    @State private var searchText: String = ""
    @State private var isReversed: Bool = false

    private var filteredItems: [ComicTocItem] {
        let base = isReversed ? Array(viewModel.tocItems.reversed()) : viewModel.tocItems
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoadingToc {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在抓取全本话数目录…")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                } else if viewModel.tocItems.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("暂未识别到话数目录")
                            .font(.headline)
                        Text("可点击右上角刷新重试，或在阅读页直接点击上一话/下一话。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                } else {
                    List(filteredItems) { item in
                        let isCurrent = ComicExtractor.isSameURL(item.url, viewModel.currentChapter?.url ?? "")
                        let key = ComicChapter.normalizeURLKey(item.url) ?? item.url
                        let isCached = viewModel.cachedChapterURLs.contains(key)

                        Button {
                            onSelectChapter(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Text(item.title)
                                    .font(.subheadline.weight(isCurrent ? .bold : .regular))
                                    .foregroundColor(isCurrent ? .qmAccent : .primary)
                                    .lineLimit(1)
                                Spacer()
                                if isCached {
                                    Text("已缓存")
                                        .font(.caption2)
                                        .foregroundColor(.green)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.12))
                                        .clipShape(Capsule())
                                }
                                if isCurrent {
                                    Image(systemName: "eye.fill")
                                        .font(.caption)
                                        .foregroundColor(.qmAccent)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .searchable(text: $searchText, prompt: "搜索话数或章节名")
                }
            }
            .navigationTitle("目录（共 \(viewModel.tocItems.count) 话）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        isReversed.toggle()
                    } label: {
                        Label(isReversed ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                            .font(.caption)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            Task { await viewModel.loadTocIfNeeded(forceRefresh: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        Button("关闭") { dismiss() }
                    }
                }
            }
            .task {
                if viewModel.tocItems.isEmpty {
                    await viewModel.loadTocIfNeeded()
                }
            }
        }
    }
}
