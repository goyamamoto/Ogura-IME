import Foundation
#if os(Windows)
import WinSDK
#endif

/// Storage location inside the app's own sandbox container.
///
/// We do not use an App Group (shared container). With ad-hoc signing and no certificate, the app cannot have an App Group tied to a Team ID,
/// and on macOS 15 and later, every access to such a shared container asks the user for permission to "access data from other apps".
/// Inside the sandbox this is `~/Library/Containers/<bundle id>/Data/Library/Application Support/Ogura`.
public enum AppContainer {
    #if os(macOS) || os(Linux) || os(Windows)
    /// On Linux, `ogura` in the user's data folder ($XDG_DATA_HOME, by default ~/.local/share). On Windows, `Ogura` in the
    /// user's local application data (%LOCALAPPDATA%)
    public static func applicationSupportDirectoryURL(fileManager: FileManager = .default) -> URL {
        #if os(Linux)
        return XDGDirectory.data.appendingPathComponent("ogura", isDirectory: true)
        #elseif os(Windows)
        return WindowsDirectory.localData().appendingPathComponent("Ogura", isDirectory: true)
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

#if os(Windows)
extension AppContainer {
    /// Where the models and dictionaries are: %OGURA_RESOURCES%, else the folder `resources` next to the program
    public static func resourcesDirectoryURL() -> URL {
        Self.resourcesDirectoryURL(environment: ProcessInfo.processInfo.environment)
    }

    static func resourcesDirectoryURL(environment: [String: String]) -> URL {
        if let folder = environment["OGURA_RESOURCES"], !folder.isEmpty {
            return URL(fileURLWithPath: folder, isDirectory: true)
        }
        return Self.programDirectoryURL().appendingPathComponent("resources", isDirectory: true)
    }

    /// Where the settings and the user's own words are: `Ogura` in the user's roaming application data (%APPDATA%)
    public static func settingsDirectoryURL() -> URL {
        WindowsDirectory.roamingData().appendingPathComponent("Ogura", isDirectory: true)
    }

    /// The folder of the program that runs (GetModuleFileNameW)
    public static func programDirectoryURL() -> URL {
        var buffer = [WCHAR](repeating: 0, count: 32768)
        let length = Int(GetModuleFileNameW(nil, &buffer, DWORD(buffer.count)))
        let path = String(decoding: buffer.prefix(length), as: UTF16.self)
        return URL(fileURLWithPath: path, isDirectory: false).deletingLastPathComponent()
    }
}

/// The user's folders on Windows, from the variables Windows sets for each user: the variable when it holds an absolute
/// path, else Windows' own place under the user's profile
enum WindowsDirectory {
    /// %LOCALAPPDATA%: what stays on this computer (the learning data)
    static func localData(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        Self.url(variable: "LOCALAPPDATA", under: ["AppData", "Local"], environment: environment)
    }

    /// %APPDATA%: what goes with the user to another computer of a domain (the settings, the user's words)
    static func roamingData(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        Self.url(variable: "APPDATA", under: ["AppData", "Roaming"], environment: environment)
    }

    private static func url(variable: String, under components: [String], environment: [String: String]) -> URL {
        if let value = environment[variable], Self.isAbsolute(value) {
            return URL(fileURLWithPath: value, isDirectory: true)
        }
        return components.reduce(FileManager.default.homeDirectoryForCurrentUser) {
            $0.appendingPathComponent($1, isDirectory: true)
        }
    }

    /// A path from a drive (C:\…, C:/…) or a share (\\server\…)
    static func isAbsolute(_ path: String) -> Bool {
        let characters = Array(path.utf8.prefix(3))
        if characters.count == 3, characters[0].isASCIILetter, characters[1] == UInt8(ascii: ":"), characters[2] == UInt8(ascii: "\\") || characters[2] == UInt8(ascii: "/") {
            return true
        }
        return path.hasPrefix("\\\\") || path.hasPrefix("//")
    }
}

private extension UInt8 {
    var isASCIILetter: Bool {
        (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains(self) || (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(self)
    }
}
#endif
