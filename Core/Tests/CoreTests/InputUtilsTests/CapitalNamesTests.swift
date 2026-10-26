#if canImport(ContinuationMLX)
import ContinuationMLX
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// Place names the lexicon does not know, known only when typed starting with a capital (capital_names.tsv, see
// `ScriptLexicon`): without them a name ends where a known word ends (Florid+兄旅行 for Floridaniryokou), with them
// it ends as typed. Typed in lower case the names are unknown, so Japanese spelled like one (kennyaku, kazanga) reads
// as before.

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let scriptModel = repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true)
private let models = EvaluationModels(repository: repository, environment: [:])
/// The bundled reading judge of the naturalness checks, where the tree has it
private let readingJudge = try? CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))
private let hasModels = models.hasZenzai && readingJudge != nil

@Test("大文字で始めたときだけ知っている地名: Florida は知っていて florida は知らない。ほかの語は大文字に関係なく知っている")
func capitalNamesAreKnownOnlyWithTheirCapital() throws {
    let lexicon = try ScriptLexicon(contentsOf: scriptModel.appendingPathComponent("lexicon.tsv"))
    #expect(lexicon.spelling(of: "Florida") == "Florida")
    #expect(lexicon.knownSpelling(of: "Florida") != nil)
    #expect(lexicon.spelling(of: "florida") == nil)
    #expect(lexicon.knownSpelling(of: "florida") == nil)
    #expect(lexicon.spelling(of: "Kenya") == "Kenya")
    #expect(lexicon.spelling(of: "kenya") == nil)
    // A word of the lexicon itself is known however it is typed
    #expect(lexicon.spelling(of: "tokyo") == "tokyo")
    #expect(lexicon.spelling(of: "Tokyo") == "Tokyo")
}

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
            scriptModelDirectoryURL: scriptModel,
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

/// Place names typed with a capital: they end as typed
private let placeNames: [(keys: String, committed: String)] = [
    ("Floridaniryokouniikimasu.", "Floridaに旅行に行きます。"),
    ("Floridakarakimashita.", "Floridaから来ました。"),
    ("Bermudaniryokouniikimasu.", "Bermudaに旅行に行きます。"),
    ("Hawaiiniryokouniikimasu.", "Hawaiiに旅行に行きます。"),
    ("Dubainiryokouniikimasu.", "Dubaiに旅行に行きます。"),
    ("Singaporekarakimashita.", "Singaporeから来ました。"),
    ("Kenyakarakimashita.", "Kenyaから来ました。")
]

@MainActor
@Test("大文字で始めた地名: 辞書にない地名も打ったところで終わる（Floridaに、Hawaiiに）", .enabled(if: hasModels), arguments: placeNames.indices)
func placeNameTypedWithACapitalEndsAsTyped(row: Int) {
    let sentence = placeNames[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// Japanese in lower case spelled like a place name, or starting like one: it stays Japanese
private let japanese: [(keys: String, committed: String)] = [
    ("kennyakushiteiru.", "倹約している。"),
    ("kazangafunkashita.", "火山が噴火した。"),
    ("hebiganiwaniita.", "蛇が庭にいた。"),
    ("kanojohagakuseidesu.", "彼女は学生です。"),
    ("haikouninattashougakkou.", "廃校になった小学校。"),
    ("mainenkaisaisareru.", "毎年開催される。")
]

@MainActor
@Test("小文字の日本語: 地名と同じ綴りでも日本語のまま（倹約、火山、蛇）", .enabled(if: hasModels), arguments: japanese.indices)
func japaneseSpelledLikeAPlaceNameStaysJapanese(row: Int) {
    let sentence = japanese[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}
#endif
