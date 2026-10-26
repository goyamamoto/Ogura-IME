#if canImport(ContinuationMLX)
import ContinuationMLX
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// A clause resized after → with Zenzai: the conversion of the clause reads the clauses before it (see
// ClauseContextTests). The keys a user pressed: nihongodekakaretabunshouwouchimasu., Space (日本語で書かれた文章を打ちます。),
// → to the last clause, Shift+→ (the clause wraps to its first character), Shift+→ until it is whole again. Without the
// clauses before it the clause showed 撃ちます。 for うちます。.
//
// It does not run in a normal test run. Run it like this:
//
//     OGURA_CLAUSE_CONTEXT_EVAL=1 OGURA_EVAL_APP_SETTINGS=1 swift test --package-path Core --filter resizedLastClauseWithZenzai
//
// - The Zenzai models and the supplementary dictionary are the app's when they are built in the repository (see
//   `EvaluationModels`), with the bundled identification model and reading judge.
// - `OGURA_EVAL_APP_SETTINGS=1` runs with the settings the app is usually run with (inference limit 8, half-width
//   symbols and spaces) instead of the defaults.
// - Results go to stdout (lines starting with `EVAL`): what the clauses show after each key.

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let environment = ProcessInfo.processInfo.environment
private let models = EvaluationModels(repository: repository, environment: environment)
private let readingJudge = try? CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))

/// With `OGURA_EVAL_APP_SETTINGS=1`, the settings the app is usually run with, for this process only (the argument
/// domain is never written to disk, so evaluations running at the same time keep their defaults)
private func useAppSettings() -> Bool {
    guard environment["OGURA_EVAL_APP_SETTINGS"] == "1" else {
        return false
    }
    UserDefaults.standard.setVolatileDomain([
        Config.ZenzaiInferenceLimit.key: 8,
        Config.TypeHalfWidthSymbols.key: true,
        Config.TypeHalfSpace.key: true
    ], forName: UserDefaults.argumentDomain)
    return true
}

@MainActor
private final class ClauseHost: InputSessionHost {
    var inserted: [String] = []
    /// What the app has on the left of the input
    let left: String
    init(left: String) { self.left = left }
    var before = ""
    var focused = ""
    var rest = ""
    var shown: String { "\(self.before)[\(self.focused)]\(self.rest)" }
    func insertText(_ text: String) { self.inserted.append(text) }
    func updateMarkedText(_ markedText: SegmentsManager.MarkedText) {
        let parts = Array(markedText)
        let focusedIndex = parts.firstIndex { $0.focus == .focused }
        self.before = parts.prefix(focusedIndex ?? 0).map(\.content).joined()
        self.focused = focusedIndex.map { parts[$0].content } ?? parts.map(\.content).joined()
        self.rest = focusedIndex.map { parts.dropFirst($0 + 1).map(\.content).joined() } ?? ""
    }
    func switchInputMode(_ language: InputLanguage) {}
    func candidateRow(forNumberKey number: Int) -> Int { number - 1 }
    func leftSideContext(maxCount: Int) -> String? { String(self.left.suffix(maxCount)) }
    func rightSideContext(maxCount: Int) -> String? { nil }
}

/// Whether typing stops before Space (the thorough conversion shown first) or Space comes right after the last key
private let pausesBeforeSpace = [true, false]
/// What the app has on the left: nothing (the start of a document), a sentence before, or the same sentence typed
/// before it once or twice, on lines of their own (the conversion reads the last line only) or on the same line
private let appLefts = [
    "",
    "昨日は資料を読みました。",
    "日本語で書かれた文章を打ちます。\n",
    "日本語で書かれた文章を打ちます。\n日本語で書かれた文章を打ちます。\n",
    "日本語で書かれた文章を打ちます。",
    "日本語で書かれた文章を打ちます。日本語で書かれた文章を打ちます。"
]

@MainActor
@Test(.enabled(if: environment["OGURA_CLAUSE_CONTEXT_EVAL"] == "1" && models.hasZenzai), arguments: pausesBeforeSpace, appLefts)
func resizedLastClauseWithZenzai(pause: Bool, left: String) {
    let appSettings = useAppSettings()
    print("EVAL models: \(models.description) judge=\(readingJudge != nil) app settings=\(appSettings) pause before Space=\(pause) app left=\(left.debugDescription) background=\(TypingPauses.backgroundDescription(environment))")
    // With OGURA_EVAL_BACKGROUND=<n>, typing converts in the background as in the app (see `TypingPauses`)
    let pauses = TypingPauses(environment: environment)
    let manager = SegmentsManager(
        kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
        applicationDirectoryURL: freshTestLearningDirectory(),
        personalizationDirectoryURL: nil,
        context: .init(
            useZenzai: true,
            resourcesDirectoryURL: models.resourcesDirectoryURL,
            liveConversionEnabled: true,
            learnedScriptIdentification: true,
            scriptModelDirectoryURL: repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true),
            zenzaiWeightURL: models.zenzaiWeightURL,
            supplementaryDictionaryURL: models.supplementaryDictionaryURL,
            zenzaiCheckWeightURL: models.zenzaiCheckWeightURL,
            zenzaiSecondOpinion: models.zenzaiSecondOpinion,
            readingJudge: readingJudge,
            conversionScheduler: pauses.conversions
        )
    )
    let session = InputSession(segmentsManager: manager, settingsProvider: {
        InputSession.Settings(
            liveConversionEnabled: true,
            keyBindingStyle: .msIME,
            inputStyle: .mapped(id: .defaultRomanToKana),
            typeHalfWidthSymbols: Config.TypeHalfWidthSymbols().value
        )
    }, typingPauseScheduler: pauses.scheduler)
    let host = ClauseHost(left: left)
    session.host = host
    func press(_ name: String, _ code: UInt16, _ modifiers: KeyEventCore.ModifierFlag = []) {
        _ = session.handle(KeyEventCore(modifierFlags: modifiers, characters: code == 49 ? " " : nil, charactersIgnoringModifiers: code == 49 ? " " : nil, keyCode: code))
        print("EVAL \(name)\t\(host.shown)\tleft=\(manager.lastConversionContexts?.left ?? "nil")")
    }
    for character in "nihongodekakaretabunshouwouchimasu." {
        let text = String(character)
        _ = session.handle(KeyEventCore(modifierFlags: [], characters: text, charactersIgnoringModifiers: text, keyCode: 0))
        pauses.keyTyped()
    }
    if pause {
        pauses.pause()
    }
    print("EVAL typed\t\(host.shown)")
    press("Space", 49)
    for _ in 0 ..< 10 where !host.rest.isEmpty {
        press("→", 124)
    }
    let last = host.focused
    press("Shift+→", 124, [.shift])
    for _ in 0 ..< 20 where !host.rest.isEmpty {
        press("Shift+→", 124, [.shift])
    }
    print("EVAL last clause before\t\(last)\tafter\t\(host.focused)")
    #expect(host.focused == last, "\(last) → \(host.focused)")
}
#endif
