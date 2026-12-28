import Foundation
import SwiftUI

@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    private let settingsKey = "com.qingman.settings.v1"

    @Published public var settings: ComicReaderSettings {
        didSet { persist() }
    }

    @Published public var geminiAPIKey: String {
        didSet {
            KeychainHelper.saveGeminiAPIKey(geminiAPIKey)
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(ComicReaderSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = ComicReaderSettings()
        }
        self.geminiAPIKey = KeychainHelper.loadGeminiAPIKey()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    public var hasGeminiAPIKey: Bool {
        !geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
