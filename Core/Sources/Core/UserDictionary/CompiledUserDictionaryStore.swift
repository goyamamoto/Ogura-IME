import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public enum CompiledUserDictionaryStore {
    enum BuildError: Error {
        case missingCharIDFile
    }

    public static func directoryURL(memoryDirectoryURL: URL) -> URL {
        memoryDirectoryURL.appendingPathComponent("UserDictionary", isDirectory: true)
    }

    public static func exportCurrentDictionaries(memoryDirectoryURL: URL) throws {
        try Self.rebuild(
            entries: Self.currentEntries(),
            directoryURL: Self.directoryURL(memoryDirectoryURL: memoryDirectoryURL)
        )
    }

    public static func hasExportedDictionary(memoryDirectoryURL: URL) -> Bool {
        Self.hasCompiledDictionary(at: Self.directoryURL(memoryDirectoryURL: memoryDirectoryURL))
    }

    private static func currentEntries() -> [DicdataElement] {
        let userEntries = Config.UserDictionary().value.items.map { item in
            let ruby = item.reading.toKatakana()
            return DicdataElement(word: item.word, ruby: ruby, cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
        }
        let systemEntries = Config.SystemUserDictionary().value.items.map { item in
            let ruby = item.reading.toKatakana()
            return DicdataElement(word: item.word, ruby: ruby, cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
        }
        return userEntries + systemEntries
    }

    static func hasCompiledDictionary(at directoryURL: URL) -> Bool {
        ["user.louds", "user.loudschars2", "user0.loudstxt3"].allSatisfy {
            FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent($0, isDirectory: false).path)
        }
    }

    static func rebuild(entries: [DicdataElement], directoryURL: URL, charIDFileURL: URL? = nil) throws {
        let fileManager = FileManager.default
        let parentURL = directoryURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)

        let temporaryURL = parentURL.appendingPathComponent(
            "\(directoryURL.lastPathComponent).building-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: temporaryURL, withIntermediateDirectories: true)

        do {
            if !entries.isEmpty {
                guard let charIDFileURL = charIDFileURL ?? Self.defaultCharIDFileURL() else {
                    throw BuildError.missingCharIDFile
                }
                let supportedCharacters = Set(try String(contentsOf: charIDFileURL, encoding: .utf8))
                let indexableEntries = entries.filter {
                    !$0.ruby.isEmpty && $0.ruby.allSatisfy(supportedCharacters.contains)
                }
                if !indexableEntries.isEmpty {
                    try DictionaryBuilder.exportDictionary(
                        entries: indexableEntries,
                        to: temporaryURL,
                        baseName: "user",
                        shardByFirstCharacter: false,
                        charIDFileURL: charIDFileURL
                    )
                }
            }

            if fileManager.fileExists(atPath: directoryURL.path) {
                try fileManager.removeItem(at: directoryURL)
            }
            try fileManager.moveItem(at: temporaryURL, to: directoryURL)
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw error
        }
    }

    /// The dictionary's character table (Dictionary/louds/charID.chid): from the bundles the process already knows
    /// (`Bundle.allBundles` and `Bundle.allFrameworks`) when one of them has it, else from a bundle in the main bundle's
    /// resources (`bundleURLs`). The same file either way; the resources are listed only when the known bundles do not
    /// have it (on Windows the known bundles are none, measured), and then without the bundles' own files (the
    /// dictionary's bundle holds thousands, which Windows Defender scanned one by one in a server's first start: 3,751
    /// scans, 11 s and more)
    static func defaultCharIDFileURL() -> URL? {
        _ = DicdataStore.withDefaultDictionary(preloadDictionary: false)
        let fileManager = FileManager.default
        let charIDFile = { (resourceURL: URL) in
            resourceURL.appendingPathComponent("Dictionary/louds/charID.chid", isDirectory: false)
        }
        let known = (Bundle.allBundles + Bundle.allFrameworks).compactMap(\.resourceURL)
        if let found = known.lazy.map(charIDFile).first(where: { fileManager.fileExists(atPath: $0.path) }) {
            return found
        }
        guard let mainResourceURL = Bundle.main.resourceURL else {
            return nil
        }
        return Self.bundleURLs(in: mainResourceURL).lazy
            .map { url in
                if let bundle = Bundle(url: url), let resourceURL = bundle.resourceURL {
                    return resourceURL
                }
                return url.appendingPathComponent("Contents/Resources", isDirectory: true)
            }
            .map(charIDFile)
            .first {
                fileManager.fileExists(atPath: $0.path)
            }
    }

    /// The `.bundle` items under `folder` (hidden ones left out), in the order the directory enumerator gives them,
    /// without listing what is inside one: once a bundle is found, its descendants are skipped. A bundle nested inside
    /// another bundle is therefore not found; neither SwiftPM's nor Swift Build's layout of resource bundles makes one
    static func bundleURLs(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var bundles: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "bundle" {
            bundles.append(url)
            enumerator.skipDescendants()
        }
        return bundles
    }
}
