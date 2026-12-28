import SwiftUI

@main
struct QingManApp: App {
    @StateObject private var settingsStore = SettingsStore.shared
    @StateObject private var cacheService = OfflineCacheService.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(settingsStore)
                .environmentObject(cacheService)
        }
    }
}
