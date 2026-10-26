#if canImport(ContinuationMLX)
import ContinuationMLX
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// Lower-case words of code and commands before Japanese, where romaji joins the word's last letter to the kana after it.
// - A word the lexicon knows whose last consonant starts the kana after it (root|yu-za- read as ろおちゅーざー, vim|arui
//   read as ゔぃまるい): the identification layer gives the word a chance, and the naturalness checks compare it, reading
//   the kana over the keys after the word (see `ScriptTagger.possibleWords`), also when a word of another extent is the
//   one in doubt (roo).
// - A letter romaji would leave unread between kana (the d of いdフィールド for idfi-rudo, the second c of これはっc for
//   korehacc): Japanese never has one, so it ends a Latin word, the one the model finds likeliest (see
//   `ScriptTaggerLattice.keepingStrandedLatin`). The keys after it read as kana as before (vw|tanni, not vwtan).

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let models = EvaluationModels(repository: repository, environment: [:])
private let readingJudge = try? CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))
private let hasModels = models.hasZenzai && readingJudge != nil

/// What typing `keys`, a pause and Enter commit: live conversion with Zenzai, the bundled identification model and the
/// bundled reading judge
@MainActor
private func committed(_ keys: String) -> String {
    final class Host: InputSessionHost {
        var inserted: [String] = []
        func insertText(_ text: String) { self.inserted.append(text) }
        func updateMarkedText(_ markedText: SegmentsManager.MarkedText) {}
        func switchInputMode(_ language: InputLanguage) {}
        func candidateRow(forNumberKey number: Int) -> Int { number - 1 }
        func leftSideContext(maxCount: Int) -> String? { "" }
        func rightSideContext(maxCount: Int) -> String? { nil }
    }
    let pauses = TypingPauses()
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
            readingJudge: readingJudge
        )
    )
    let session = InputSession(segmentsManager: manager, settingsProvider: {
        InputSession.Settings(liveConversionEnabled: true, keyBindingStyle: .msIME, inputStyle: .mapped(id: .defaultRomanToKana), typeHalfWidthSymbols: true)
    }, typingPauseScheduler: pauses.scheduler)
    let host = Host()
    session.host = host
    for character in keys {
        let text = String(character)
        _ = session.handle(KeyEventCore(modifierFlags: character.isUppercase ? [.shift] : [], characters: text, charactersIgnoringModifiers: text.lowercased(), keyCode: 0))
    }
    pauses.pause()
    _ = session.handle(KeyEventCore(modifierFlags: [], characters: "\r", charactersIgnoringModifiers: "\r", keyCode: 0x24))
    return host.inserted.joined()
}

/// Words whose last consonant romaji joins to the kana after them, and words ending at a letter romaji leaves unread
private let lowerCaseWords: [(keys: String, committed: String)] = [
    ("rootyu-za-nikonoakusesuwoseigennshitekudasai", "rootユーザーにこのアクセスを制限してください"),
    ("rootyu-za-nobaaiha", "rootユーザーの場合は"),
    ("tsuujouhavimaruihaemacsdeshou", "通常はvimあるいはemacsでしょう"),
    ("pata-nnnoko-dohaidfi-rudonoataiwoshiyoushimasu", "パターンのコードはidフィールドの値を使用します"),
    ("korehacc,bcc,kennmeiwofukumureidesu", "これはcc,bcc、件名を含む例です")
]

/// Japanese that stays Japanese: a known word's letters inside it, a letter left unread at the end while typing, and
/// letters a word of their own (vw before 単位)
private let staysAsItIs: [(keys: String, committed: String)] = [
    ("kihonntekini,vwtannihazu-mushitaatainikasannshimasu", "基本的に、vw単位はズームした値に加算します"),
    ("sakewonomu", "酒を飲む"),
    ("mineninoboru", "峰に登る"),
    ("tarakowotabeta", "たらこを食べた"),
    ("kinouhagakkounimodorimashitaga", "昨日は学校に戻りましたが")
]

@MainActor
@Test(.enabled(if: hasModels), arguments: lowerCaseWords)
func lowerCaseWordsEndAtTheirLetters(_ sentence: (keys: String, committed: String)) {
    #expect(committed(sentence.keys) == sentence.committed)
}

@MainActor
@Test(.enabled(if: hasModels), arguments: staysAsItIs)
func japaneseAroundLowerCaseLettersStays(_ sentence: (keys: String, committed: String)) {
    #expect(committed(sentence.keys) == sentence.committed)
}
#endif
