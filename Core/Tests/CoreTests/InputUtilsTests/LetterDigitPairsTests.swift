#if canImport(ContinuationMLX)
import ContinuationMLX
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// Letters with digits joined by a kana (v1とv2, typed v1tov2). The model may read the kana's keys on into the letter
// after them as a word it knows (tov, top, toc). The letter is one romaji leaves unread before its digit, a word of its
// own as such letters are (see `ScriptTaggerLattice.keepingStrandedLatin`), so the naturalness checks compare the word
// starting after the kana as well (see `TaggerScriptIdentifier.shorterWords`), and Zenzai decides: v1とv2, and top10
// stays top10.

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let scriptModel = repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true)
private let models = EvaluationModels(repository: repository, environment: [:])
/// The bundled reading judge of the naturalness checks, where the tree has it
private let readingJudge = try? CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))
private let hasModels = models.hasZenzai && readingJudge != nil

/// The words starting after a kana that the identification layer offers the checks for the finished input of `keys`
private func wordsAfterKana(_ keys: String) throws -> [String] {
    let identifier = try TaggerScriptIdentifier(modelDirectory: scriptModel, converter: KanaKanjiConverter.withDefaultDictionary(), naturalnessChecked: true)
    var text = ComposingText()
    for key in keys {
        text.insertAtCursorPosition([.init(piece: .key(intention: KeyMap.h2zMap(key), input: key, modifiers: key.isUppercase ? [.shift] : []), inputStyle: .mapped(id: .defaultRomanToKana))])
    }
    let input = try #require(TypedInput(text, finished: true))
    return identifier.segment(input).shorterWords.filter(\.afterKana).map(\.shorter.word)
}

@Test("かなのあとから始まる英字の語も比べる: v1tov2 の tov は、と と v2 の v に分けて読む形も出す")
func aWordStartingAfterAKanaIsCompared() throws {
    #expect(try wordsAfterKana("konosofutonihav1tov2gaarimasu.") == ["v"])
    // Keys after the kana that read as kana are not letters left unread: no such word
    #expect(try wordsAfterKana("Python2toPython3gaarimasu.").isEmpty)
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

/// Letters with digits joined by と, where the model read と's keys on into a word it knows (tov, top, tox, toc)
private let joined: [(keys: String, committed: String)] = [
    ("konosofutonihav1tov2gaarimasu", "このソフトにはv1とv2があります"),
    ("p1top2wohikakushimasu.", "p1とp2を比較します。"),
    ("x1tox2noataiwokimemasu.", "x1とx2の値を決めます。"),
    ("c1toc2gaarimasu.", "c1とc2があります。")
]

@MainActor
@Test("英字と数字の組を「と」でつなぐ: v1とv2、p1とp2（tov や top と読まない）", .enabled(if: hasModels), arguments: joined.indices)
func letterDigitPairsJoinedByTo(row: Int) {
    let sentence = joined[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// Words that are words, before their digits, and pairs that read right before
private let staysAsItIs: [(keys: String, committed: String)] = [
    ("top10norisutowomimasu.", "top10のリストを見ます。"),
    ("toc2nohennkouwomimasu.", "toc2の変更を見ます。"),
    ("tox21noke-suwoshirabemasu.", "tox21のケースを調べます。"),
    ("Python2toPython3gaarimasu.", "Python2とPython3があります。"),
    ("v1karav2nihennkoushimashita.", "v1からv2に変更しました。")
]

@MainActor
@Test("数字の前の英単語と、前から正しかった組はそのまま（top10、toc2、Python2とPython3）", .enabled(if: hasModels), arguments: staysAsItIs.indices)
func wordsBeforeDigitsStayAsTheyWere(row: Int) {
    let sentence = staysAsItIs[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}
#endif
