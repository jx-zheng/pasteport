import Foundation
import PasteportCore

public final class SettingsStore {
    public static let defaultStorageKey = "pasteport.settings.v1"

    private let userDefaults: UserDefaults
    private let key: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(userDefaults: UserDefaults = .standard, key: String = SettingsStore.defaultStorageKey) {
        self.userDefaults = userDefaults
        self.key = key
    }

    public func load() -> AppSettings {
        guard let data = userDefaults.data(forKey: key),
              let decoded = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func save(_ settings: AppSettings) {
        guard let data = try? encoder.encode(settings) else { return }
        userDefaults.set(data, forKey: key)
    }
}
