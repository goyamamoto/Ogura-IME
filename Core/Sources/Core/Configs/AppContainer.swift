import Foundation

/// Storage location inside the app's own sandbox container.
///
/// We do not use an App Group (shared container). With ad-hoc signing and no certificate, the app cannot have an App Group tied to a Team ID,
/// and on macOS 15 and later, every access to such a shared container asks the user for permission to "access data from other apps".
/// Inside the sandbox this is `~/Library/Containers/<bundle id>/Data/Library/Application Support/Ogura`.
public enum AppContainer {
    #if os(macOS) || os(Linux)
    /// On Linux, `ogura` in the user's data folder ($XDG_DATA_HOME, by default ~/.local/share)
    public static func applicationSupportDirectoryURL(fileManager: FileManager = .default) -> URL {
        #if os(Linux)
        return XDGDirectory.data.appendingPathComponent("ogura", isDirectory: true)
        #else
        return Self.applicationSupportDirectoryURL(
            libraryApplicationSupportURL: fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        )
        #endif
    }

    static func applicationSupportDirectoryURL(libraryApplicationSupportURL: URL) -> URL {
        libraryApplicationSupportURL.appendingPathComponent("Ogura", isDirectory: true)
    }

    /// Where learning history and the user dictionary are stored
    public static func memoryDirectoryURL(fileManager: FileManager = .default) -> URL {
        Self.applicationSupportDirectoryURL(fileManager: fileManager)
            .appendingPathComponent("memory", isDirectory: true)
    }

    /// Where the personalized models (`lm_*.marisa`) produced by Tuner are stored
    public static func personalizationDirectoryURL(fileManager: FileManager = .default) -> URL {
        Self.applicationSupportDirectoryURL(fileManager: fileManager)
            .appendingPathComponent("p13n_v1", isDirectory: true)
    }
    #endif
}

#if os(Linux)
extension AppContainer {
    /// Where the models and dictionaries are: $OGURA_RESOURCES, else the installed ones
    public static func resourcesDirectoryURL() -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["OGURA_RESOURCES"] ?? "/usr/share/ogura", isDirectory: true)
    }
}

/// The user's folders by the XDG base directory specification: the variable when it holds an absolute path, else the
/// specification's place under the home folder
enum XDGDirectory {
    static var data: URL {
        Self.url(variable: "XDG_DATA_HOME", under: ".local/share")
    }

    static var config: URL {
        Self.url(variable: "XDG_CONFIG_HOME", under: ".config")
    }

    private static func url(variable: String, under path: String) -> URL {
        if let value = ProcessInfo.processInfo.environment[variable], value.hasPrefix("/") {
            return URL(fileURLWithPath: value, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path, isDirectory: true)
    }
}
#endif
