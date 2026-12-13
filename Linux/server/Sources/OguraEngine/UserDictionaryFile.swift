import Core
import Foundation

/// The user's own words: a file the user writes, a word a line, its reading and the word with a tab between them. What
/// Mozc and Google's input method export has the same form (with more after another tab, which is left out).
struct UserDictionaryFile {
    let url: URL
    private var read: Stamp?

    private struct Stamp: Equatable {
        var modified: Date
        var size: Int
    }

    /// ~/.config/ogura/dictionary.tsv; on Windows %APPDATA%\Ogura\dictionary.tsv
    static func defaultURL() -> URL {
        #if os(Windows)
        return AppContainer.settingsDirectoryURL().appendingPathComponent("dictionary.tsv", isDirectory: false)
        #else
        let environment = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
        let folder = environment.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config", isDirectory: true)
        return folder.appendingPathComponent("ogura/dictionary.tsv", isDirectory: false)
        #endif
    }

    init(url: URL) {
        self.url = url
    }

    /// The words, when the file is there and not the one read last
    mutating func changedEntries() -> [Config.UserDictionaryEntry]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: self.url.path) else {
            // Its words go with the file
            defer { self.read = nil }
            return self.read == nil ? nil : []
        }
        let stamp = Stamp(modified: attributes[.modificationDate] as? Date ?? .distantPast, size: (attributes[.size] as? NSNumber)?.intValue ?? 0)
        guard stamp != self.read, let text = try? String(contentsOf: self.url, encoding: .utf8) else {
            return nil
        }
        self.read = stamp
        return Self.entries(of: text)
    }

    /// Lines without two fields, and comments (# and Mozc's !), are left out
    static func entries(of text: String) -> [Config.UserDictionaryEntry] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard !line.hasPrefix("#"), !line.hasPrefix("!"), fields.count >= 2, !fields[0].isEmpty, !fields[1].isEmpty else {
                return nil
            }
            return Config.UserDictionaryEntry(word: fields[1], reading: fields[0])
        }
    }
}
