import Foundation

/// namespace for `Config`
public enum Config {
    #if os(Linux)
    /// The settings file in the user's configuration folder
    public static let storage = SettingsFile(url: XDGDirectory.config.appendingPathComponent("ogura/settings.json", isDirectory: false))
    #elseif os(Windows)
    /// The settings file in the user's roaming application data: %APPDATA%\Ogura\settings.json
    public static let storage = SettingsFile(url: AppContainer.settingsDirectoryURL().appendingPathComponent("settings.json", isDirectory: false))
    #else
    /// Inside the sandbox this is the settings file in the app's own container (the App Group suite is not used)
    nonisolated(unsafe) public static let userDefaults: UserDefaults = .standard
    private static var storage: UserDefaults {
        Self.userDefaults
    }
    #endif

    public static func object(forKey key: String) -> Any? {
        Self.storage.object(forKey: key)
    }

    public static func data(forKey key: String) -> Data? {
        Self.storage.data(forKey: key)
    }

    public static func string(forKey key: String) -> String? {
        Self.storage.string(forKey: key)
    }

    public static func set(_ value: Any?, forKey key: String) {
        Self.storage.set(value, forKey: key)
    }
}

public protocol ConfigItem<Value> {
    static var key: String { get }
    associatedtype Value: Codable
    var value: Value { get nonmutating set }
}
