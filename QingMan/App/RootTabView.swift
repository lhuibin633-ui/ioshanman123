import SwiftUI

enum AppTab: Hashable {
    case bookshelf
    case aiSearch
    case browser
}

struct RootTabView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService

    @StateObject private var bookshelfVM = BookshelfViewModel()
    @StateObject private var browserVM = BrowserViewModel()
    @State private var selectedTab: AppTab = .bookshelf
    @State private var readerPayload: ComicReaderLaunchPayload?

    var body: some View {
        TabView(selection: $selectedTab) {
            BookshelfView(
                viewModel: bookshelfVM,
                onOpenComic: { comic in
                    readerPayload = ComicReaderLaunchPayload(
                        initialChapter: nil,
                        chapterURL: comic.lastChapterURL,
                        comicID: comic.id,
                        fallbackTitle: comic.title,
                        fallbackTocURL: comic.tocURL
                    )
                },
                onOpenInBrowser: { url in
                    selectedTab = .browser
                    browserVM.navigate(to: url)
                },
                onSwitchToAISearch: {
                    selectedTab = .aiSearch
                },
                onSwitchToBrowser: {
                    selectedTab = .browser
                }
            )
            .tabItem {
                Label("书架", systemImage: "books.vertical.fill")
            }
            .tag(AppTab.bookshelf)

            AISearchView { url in
                selectedTab = .browser
                browserVM.navigate(to: url)
            }
            .tabItem {
                Label("AI 找漫", systemImage: "sparkles")
            }
            .tag(AppTab.aiSearch)

            BrowserView(
                viewModel: browserVM,
                latestComic: bookshelfVM.comics.first,
                onEnterReader: { chapter in
                    let comicID = ComicChapter.makeComicID(
                        tocURL: chapter.tocURL,
                        chapterURL: chapter.url,
                        comicTitle: chapter.comicTitle
                    )
                    readerPayload = ComicReaderLaunchPayload(
                        initialChapter: chapter,
                        chapterURL: chapter.url,
                        comicID: comicID,
                        fallbackTitle: chapter.comicTitle,
                        fallbackTocURL: chapter.tocURL
                    )
                },
                onResumeLatest: { comic in
                    readerPayload = ComicReaderLaunchPayload(
                        initialChapter: nil,
                        chapterURL: comic.lastChapterURL,
                        comicID: comic.id,
                        fallbackTitle: comic.title,
                        fallbackTocURL: comic.tocURL
                    )
                },
                onSwitchToAISearch: {
                    selectedTab = .aiSearch
                }
            )
            .tabItem {
                Label("发现", systemImage: "safari.fill")
            }
            .tag(AppTab.browser)
        }
        .tint(Color.qmAccent)
        .task {
            await bookshelfVM.reload()
            await browserVM.loadStoredData()
        }
        .onChange(of: selectedTab) { newTab in
            if newTab == .bookshelf {
                Task { await bookshelfVM.reload() }
            }
        }
        .onChange(of: cacheService.progress?.isRunning) { running in
            if running == false {
                Task { await bookshelfVM.reload() }
            }
        }
        .fullScreenCover(item: $readerPayload, onDismiss: {
            Task { await bookshelfVM.reload() }
        }) { payload in
            ComicReaderContainerView(
                payload: payload,
                onExit: { lastChapter in
                    if let lastChapter {
                        browserVM.markRecentlyExited(url: lastChapter.url)
                    }
                    readerPayload = nil
                },
                onOpenSourceURL: { url in
                    browserVM.markRecentlyExited(url: url)
                    readerPayload = nil
                    selectedTab = .browser
                    browserVM.navigate(to: url)
                }
            )
            .environmentObject(settingsStore)
            .environmentObject(cacheService)
        }
    }
}
