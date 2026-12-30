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
                if viewModel.isLoadingToc && viewModel.tocItems.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在展开并抓取全本话数目录…")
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
                    VStack(spacing: 0) {
                        if viewModel.isLoadingToc {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .scaleEffect(0.8)
                                Text("正在自动展开/补全更多话数…")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color(.secondarySystemGroupedBackground))
                        }

                        ScrollViewReader { proxy in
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
                                .id(item.id)
                            }
                            .listStyle(.plain)
                            .searchable(text: $searchText, prompt: "搜索话数或章节名")
                            .onAppear {
                                scrollToCurrent(proxy: proxy)
                            }
                            .onChange(of: viewModel.tocItems.count) { _ in
                                scrollToCurrent(proxy: proxy)
                            }
                        }
                    }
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
                await viewModel.loadTocIfNeeded()
            }
        }
    }

    private func scrollToCurrent(proxy: ScrollViewProxy) {
        guard let curURL = viewModel.currentChapter?.url, !curURL.isEmpty,
              let target = filteredItems.first(where: { ComicExtractor.isSameURL($0.url, curURL) }) else {
            return
        }
        DispatchQueue.main.async {
            proxy.scrollTo(target.id, anchor: .center)
        }
    }
}
