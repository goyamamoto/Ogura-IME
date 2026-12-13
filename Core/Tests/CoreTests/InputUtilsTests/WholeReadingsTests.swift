#if canImport(ContinuationMLX)
import ContinuationMLX
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// The choice among whole readings (see `SegmentsManager.readingClearlyBetter`): the readings the identification layer
// finds likely are scored as wholes by the layer, Zenzai, the judge's model for whole readings and the capital head,
// and what stands stays unless another is clearly better. Without the judge's model for whole readings, the reading is
// what the checks leave, as before.

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let scriptModel = repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true)
private let judgeDirectory = repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true)
private let models = EvaluationModels(repository: repository, environment: [:])
/// The bundled reading judge, where the tree has it
private let readingJudge = try? CoreMLReadingJudge(directory: judgeDirectory)
private let hasModels = models.hasZenzai && readingJudge?.judgesWholeReadings == true

@Test("かなとして読むのに誰も日本語で使わない綴りを数える: cafe と code にはあり、kafe・ko-do・hannya・kitte・shashin と打ちかけの末尾にはない")
func unusualSpellingsAreCounted() {
    for word in ["cafe", "code"] {
        #expect(StandardRomaji.unusualSpellings(in: word, unfinished: false) >= 1, "\(word)")
    }
    for word in ["kafe", "ko-do", "hannya", "kitte", "shashin"] {
        #expect(StandardRomaji.unusualSpellings(in: word, unfinished: false) == 0, "\(word)")
    }
    // The last syllable may lack letters still to come
    for word in ["kac", "shash", "ky"] {
        #expect(StandardRomaji.unusualSpellings(in: word, unfinished: true) == 0, "\(word)")
    }
}

/// The finished input of `keys`, typed as romaji
private func typed(_ keys: String) throws -> TypedInput {
    var text = ComposingText()
    for key in keys {
        text.insertAtCursorPosition([.init(piece: .key(intention: KeyMap.h2zMap(key), input: key, modifiers: key.isUppercase ? [.shift] : []), inputStyle: .mapped(id: .defaultRomanToKana))])
    }
    return try #require(TypedInput(text, finished: true))
}

/// The Latin words of tags, as ranges of keys
private func words(of tags: [ScriptTag]) -> [Range<Int>] {
    var words: [Range<Int>] = []
    for (index, tag) in tags.enumerated() {
        switch tag {
        case .latinBegin: words.append(index ..< index + 1)
        case .latinInside: words[words.count - 1] = words[words.count - 1].lowerBound ..< index + 1
        case .japanese: break
        }
    }
    return words
}

@Test("読みの上位を順に出す: 一番目は最良の経路と同じ語、点は降順で、それぞれ score(of:) と同じ、重複なし", arguments: ["ann2desusumemashou", "Mackidetameshimashita", "atarashiicafegadekimashita.", "zoomdekaigiwosuru"])
func theLatticeGivesItsBestReadingsInOrder(keys: String) throws {
    let identifier = try TaggerScriptIdentifier(modelDirectory: scriptModel, converter: KanaKanjiConverter.withDefaultDictionary(), naturalnessChecked: true)
    let lattice = identifier.rawLattice(for: try typed(keys))
    let best = lattice.best(16)
    #expect(best.count == 16)
    #expect(best.first?.words == words(of: lattice.best()))
    #expect(zip(best, best.dropFirst()).allSatisfy { $0.score >= $1.score })
    for reading in best {
        let score = try #require(lattice.score(of: reading.words))
        #expect(abs(score - reading.score) < 1e-6, "\(reading.words)")
    }
    #expect(Set(best.map(\.words)).count == best.count)
}

// The model for whole readings is a model file of its own beside the judge's (whole.mlmodelc). A judge that loaded
// without it would make no choice among whole readings, and Ogura would quietly convert as 1.1.4 did
@Test("同梱の判定機は読み全体の判定のモデルを持ち、読みごとに点を返す。持たない判定機のフォルダでは使えない")
func theBundledJudgeJudgesWholeReadings() throws {
    let judge = try CoreMLReadingJudge(directory: judgeDirectory)
    #expect(judge.judgesWholeReadings)
    let readings = ["あん2ですすめましょう", "ann2ですすめましょう", "あんn2ですすめましょう"]
    #expect(judge.wholeScores(of: readings)?.count == readings.count)
    // The same judge without the model for whole readings
    let without = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-judge-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: without, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: without) }
    for name in ["model.mlmodelc", "tokenizer.json", "tokenizer_config.json", "special_tokens_map.json"] {
        try FileManager.default.createSymbolicLink(at: without.appendingPathComponent(name), withDestinationURL: judgeDirectory.appendingPathComponent(name))
    }
    let partial = try CoreMLReadingJudge(directory: without)
    #expect(!partial.judgesWholeReadings)
    #expect(partial.wholeScores(of: readings) == nil)
}

/// The bundled judge without its model for whole readings, as the judge on Linux is: everything else it forwards
private final class WithoutWholeReadings: ReadingJudge {
    let judge: any ReadingJudge
    init(_ judge: any ReadingJudge) { self.judge = judge }
    func scores(of readings: [String]) -> [Float]? { self.judge.scores(of: readings) }
    func capitalScores(of readings: [String]) -> [Float]? { self.judge.capitalScores(of: readings) }
}

/// What typing `keys`, a pause and Enter commit: live conversion with Zenzai, the bundled identification model and
/// `judge`
@MainActor
private func committed(_ keys: String, judge: (any ReadingJudge)? = readingJudge) -> String {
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
            readingJudge: judge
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

/// Sentences the choice among whole readings writes right, and words that were right before and stay so
private let chosenWhole: [(keys: String, committed: String)] = [
    ("ann2desusumemashou", "案2で進めましょう"),
    ("Mackidetameshimashita", "Mac機で試しました"),
    ("minenimukaimasu", "峰に向かいます"),
    ("atarashiicafegadekimashita.", "新しいcafeができました。")
]

@MainActor
@Test("読み全体で選ぶ: 案2で進めましょう、Mac機で試しました、峰に向かいます、新しいcafeができました", .enabled(if: hasModels), arguments: chosenWhole.indices)
func theWholeReadingIsChosen(row: Int) {
    let sentence = chosenWhole[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// Sentences with a word typed with a capital before kana: a known word (Win, Main) before the kana beats the longer
/// word no list knows (Wingawa), and a Japanese proper noun in romaji stays in letters (see
/// `SegmentsManager.KnownCapitalWords`)
private let knownCapitalWords: [(keys: String, committed: String)] = [
    ("genninnhaWingawaniarimashita.", "原因はWin側にありました。"),
    ("Maingawawoshirabemashita.", "Main側を調べました。"),
    ("Ogawasannniaimashita.", "Ogawaさんに会いました。"),
    ("Kanagawakennnisunndeimasu.", "Kanagawa県に住んでいます。"),
    // A common word against a longer unknown one (Go against Gogawa), and an unknown name against one letter (Ikea)
    ("Gogawanomonndai", "Go側の問題"),
    ("Gogawanomonndaidesu.", "Go側の問題です。"),
    ("genninnhaGogawaniarimashita.", "原因はGo側にありました。"),
    ("Ikeadekaguwokaimashita.", "Ikeaで家具を買いました。"),
    // A known word against a far longer proposal is no contest: Kimhae, Server stay whole
    ("Kimhaeniryokouniikimasu.", "Kimhaeに旅行に行きます。"),
    ("shiryouhaServeryoudeshita.", "資料はServer用でした。")
]

@MainActor
@Test("大文字で打った知っている語のあとのかな: Win側、Main側、Go側。ローマ字の日本の固有名詞と知らない名前は英字のまま（Ogawaさん、Kanagawa県、Ikeaで）", .enabled(if: hasModels), arguments: knownCapitalWords.indices)
func aKnownCapitalWordEndsBeforeTheKana(row: Int) {
    let sentence = knownCapitalWords[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

// The kanji after の may be 高度 or 硬度: the letters and the kana after them are what is checked
@MainActor
@Test("文の途中でも、一般的な語で英字を終える（問題はGo側の…）", .enabled(if: hasModels))
func aCommonWordEndsTheLettersInsideASentence() {
    let text = committed("monndaihaGogawanokoudodesu.")
    #expect(text.hasPrefix("問題はGo側の"), "\(text)")
}

@MainActor
@Test("読み全体で選んでも、英字の語は英字のまま（zoomで会議をする）", .enabled(if: hasModels))
func aLatinWordStaysLatin() {
    #expect(committed("zoomdekaigiwosuru").hasPrefix("zoom"))
}

// The judge on Linux has no model for whole readings: there the conversion is as 1.1.4's
@MainActor
@Test("読み全体の判定のモデルがなければ、これまでどおり（ann2で進めましょう）", .enabled(if: hasModels))
func withoutTheModelForWholeReadingsNothingChanges() throws {
    let judge = try #require(readingJudge)
    #expect(committed("ann2desusumemashou", judge: WithoutWholeReadings(judge)) == "ann2で進めましょう")
}

/// The bundled judge, telling `asked` before each score it gives a whole reading
private final class AskedJudge: ReadingJudge {
    let judge: any ReadingJudge
    var asked: () -> Void = {}
    init(_ judge: any ReadingJudge) { self.judge = judge }
    var judgesWholeReadings: Bool { self.judge.judgesWholeReadings }
    func scores(of readings: [String]) -> [Float]? { self.judge.scores(of: readings) }
    func capitalScores(of readings: [String]) -> [Float]? { self.judge.capitalScores(of: readings) }
    func wholeScores(of readings: [String]) -> [Float]? {
        self.asked()
        return self.judge.wholeScores(of: readings)
    }
}

// A key typed while the thorough conversion is made waits for it to stop. The choice among whole readings runs two models
// for each reading, so it has to stop as the conversion itself does
@MainActor
@Test("打鍵が止まったあとの変換の途中で次のキーが来たら、読み全体の比べもすぐやめる。表示は打っていたときのまま", .enabled(if: hasModels))
func theChoiceStopsOnceCalledOff() throws {
    final class Host: InputSessionHost {
        var markedText = ""
        func insertText(_ text: String) {}
        func updateMarkedText(_ markedText: SegmentsManager.MarkedText) { self.markedText = markedText.map(\.content).joined() }
        func switchInputMode(_ language: InputLanguage) {}
        func candidateRow(forNumberKey number: Int) -> Int { number - 1 }
        func leftSideContext(maxCount: Int) -> String? { "" }
        func rightSideContext(maxCount: Int) -> String? { nil }
    }
    let judge = AskedJudge(try #require(readingJudge))
    let conversions = QueuedConversions()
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
            readingJudge: judge,
            conversionScheduler: conversions
        )
    )
    let pauses = TypingPauses()
    let session = InputSession(segmentsManager: manager, settingsProvider: {
        InputSession.Settings(liveConversionEnabled: true, keyBindingStyle: .msIME, inputStyle: .mapped(id: .defaultRomanToKana), typeHalfWidthSymbols: true)
    }, typingPauseScheduler: pauses.scheduler)
    let host = Host()
    session.host = host
    for character in "ann2desusumemashou" {
        _ = session.handle(KeyEventCore(modifierFlags: [], characters: String(character), charactersIgnoringModifiers: String(character), keyCode: 0))
        conversions.runAll()
    }
    let shown = host.markedText
    var asked = 0
    // The first score of the thorough conversion is when the next key comes
    judge.asked = {
        asked += 1
        MainActor.assumeIsolated { manager.callOffThoroughConversion() }
    }
    pauses.pause()
    conversions.runAll()
    #expect(asked == 1)
    #expect(host.markedText == shown)
    #expect(manager.canShowThoroughConversion)
    // Left alone, it compares the readings to the end
    asked = 0
    judge.asked = { asked += 1 }
    pauses.pause()
    manager.requestThoroughConversionInBackground()
    conversions.runAll()
    #expect(asked > 1)
    #expect(host.markedText == "案2で進めましょう")
}
#endif
