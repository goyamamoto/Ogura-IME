import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import LinuxSupport

/// What the process shares among its inputs: the converter, the judge, the folders
@MainActor
public final class Engine {
    public struct Options: Sendable {
        /// The models and dictionaries
        public var resources: URL
        /// The learning data
        public var memory: URL
        /// The user's own words
        public var dictionary: URL = UserDictionaryFile.defaultURL()
        /// Converts while typing on a thread of its own (off: every key waits for its conversion)
        public var convertsInBackground = true
        /// Converts with the language models (off where there is nothing to run them on)
        public var usesZenzai = true

        public init(resources: URL = AppContainer.resourcesDirectoryURL(), memory: URL = AppContainer.memoryDirectoryURL()) {
            self.resources = resources
            self.memory = memory
        }
    }

    let converter: KanaKanjiConverter
    public let judge: OnnxReadingJudge?
    let options: Options
    private var dictionary: UserDictionaryFile
    private let learningDataCommitScheduler = DebouncedActionScheduler()
    private static let learningDataCommitDelay: TimeInterval = 2
    /// What 変換 and 無変換 do, for every input: the settings' `henkanKeys`
    public private(set) var henkanKeys: Settings.HenkanKeys = .convert

    public init(options: Options = Options(), judgeInBackground: Bool = true) {
        Settings.applyLinuxDefaults()
        self.options = options
        self.dictionary = UserDictionaryFile(url: options.dictionary)
        self.converter = KanaKanjiConverter.withDefaultDictionary()
        self.judge = OnnxReadingJudge(directory: options.resources.appendingPathComponent("ReadingJudge", isDirectory: true), inBackground: judgeInBackground)
        #if os(Windows)
        // No mode bits on Windows: the folder has the access of the user's profile it is in
        try? FileManager.default.createDirectory(at: options.memory, withIntermediateDirectories: true)
        #else
        try? FileManager.default.createDirectory(at: options.memory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #endif
        if !self.refreshDictionary(), !CompiledUserDictionaryStore.hasExportedDictionary(memoryDirectoryURL: options.memory) {
            StartLog.note("engine: the user's dictionary to build (the first start for this user)")
            try? CompiledUserDictionaryStore.exportCurrentDictionaries(memoryDirectoryURL: options.memory)
        }
    }

    /// The settings a front end sends: Core's (`Settings.apply`), and what the engine itself keeps
    public func apply(_ settings: Settings) {
        settings.apply()
        if let henkanKeys = settings.henkanKeys {
            self.henkanKeys = henkanKeys
        }
    }

    public func makeInput() -> Input {
        Input(engine: self)
    }

    /// Takes the user's words anew when their file has changed. True when it has
    @discardableResult
    func refreshDictionary() -> Bool {
        guard let entries = self.dictionary.changedEntries() else {
            return false
        }
        var words = Config.UserDictionary().value
        words.items = entries
        Config.UserDictionary().value = words
        ConversionLock.withLock {
            do {
                try CompiledUserDictionaryStore.exportCurrentDictionaries(memoryDirectoryURL: self.options.memory)
                self.converter.updateUserDictionaryURL(CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: self.options.memory), forceReload: true)
            } catch {
                FileHandle.standardError.write(Data("the user's words could not be taken: \(error)\n".utf8))
            }
        }
        return true
    }

    /// Writes the learning data once typing has stopped for a while
    func scheduleLearningDataCommit() {
        self.learningDataCommitScheduler.schedule(after: Self.learningDataCommitDelay) { [weak self] in
            self?.commitLearningData()
        }
    }

    func postponeLearningDataCommit() {
        self.learningDataCommitScheduler.postponeIfScheduled(after: Self.learningDataCommitDelay)
    }

    public func commitLearningData() {
        ConversionLock.withLock {
            self.converter.commitUpdateLearningData()
        }
    }
}
