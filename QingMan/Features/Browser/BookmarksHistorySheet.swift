import SwiftUI

struct BookmarksHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: BrowserViewModel
    let onSelectURL: (String) -> Void

    @State private var selectedSegment = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("分类", selection: $selectedSegment) {
                    Text("书签 (\(viewModel.bookmarks.count))").tag(0)
                    Text("历史 (\(viewModel.history.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()

                if selectedSegment == 0 {
                    if viewModel.bookmarks.isEmpty {
                        emptyState("暂无收藏书签", subtitle: "在浏览器中点击星标即可收藏常看漫画站点")
                    } else {
                        List {
                            ForEach(viewModel.bookmarks) { bm in
                                Button {
                                    onSelectURL(bm.url)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(bm.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text(bm.url)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .onDelete { offsets in
                                let urls = offsets.map { viewModel.bookmarks[$0].url }
                                Task {
                                    for u in urls {
                                        await DatabaseManager.shared.deleteBookmark(url: u)
                                    }
                                    await viewModel.loadStoredData()
                                }
                            }
                        }
                        .listStyle(.insetGrouped)
                    }
                } else {
                    if viewModel.history.isEmpty {
                        emptyState("暂无浏览历史", subtitle: "访问过的网页会自动记录在此")
                    } else {
                        List {
                            ForEach(viewModel.history) { item in
                                Button {
                                    onSelectURL(item.url)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.subheadline)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text(item.url)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                        .listStyle(.insetGrouped)
                    }
                }
            }
            .navigationTitle("书签与历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if selectedSegment == 1 && !viewModel.history.isEmpty {
                        Button("清空历史", role: .destructive) {
                            Task {
                                await DatabaseManager.shared.clearHistory()
                                await viewModel.loadStoredData()
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func emptyState(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "tray")
                .font(.largeTitle)
                .foregroundColor(.secondary)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
        }
    }
}
