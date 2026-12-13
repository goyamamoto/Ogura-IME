@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// What the conversion of a key does once: the identification layer's lattice of an input (see `TaggerLatticeMemo`), the
// text of a reading without the entries of the whole conversion (see `SegmentsManager.composed`), and the scores of the
// choice among whole readings for a text while the input is composed (see `ChoiceScores`). Each gives what doing it
// again gives.

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let scriptModel = repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true)

/// The input of `keys`, typed as romaji; finished when `finished`
private func typed(_ keys: String, finished: Bool = false) throws -> TypedInput {
    var text = ComposingText()
    for key in keys {
        text.insertAtCursorPosition([.init(piece: .key(intention: KeyMap.h2zMap(key), input: key, modifiers: key.isUppercase ? [.shift] : []), inputStyle: .mapped(id: .defaultRomanToKana))])
    }
    return try #require(TypedInput(text, finished: finished))
}

private func same(_ a: ScriptTaggerLattice, _ b: ScriptTaggerLattice) -> Bool {
    a.emissions == b.emissions && a.words == b.words && a.transitions == b.transitions && a.starts == b.starts
}

/// A lattice to keep, told apart by its one emission
private func lattice(_ mark: Double) -> ScriptTaggerLattice {
    ScriptTaggerLattice(emissions: [[mark, 0, 0]], words: [[]], transitions: Array(repeating: 0, count: 9), starts: [0, 0, 0])
}

@Test("同じ入力の格子は一度だけ作り、別の入力には作り直す。打ち終わりかどうかが違えば別の入力")
func theLatticeIsMadeOnceForTheSameInput() throws {
    let memo = TaggerLatticeMemo()
    var made = 0
    let (a, b) = (try typed("zoomde"), try typed("zoomdek"))
    #expect(memo.lattice(of: a) { made += 1; return lattice(1) }.emissions == [[1, 0, 0]])
    #expect(memo.lattice(of: a) { made += 1; return lattice(9) }.emissions == [[1, 0, 0]])
    #expect(made == 1)
    #expect(memo.lattice(of: b) { made += 1; return lattice(2) }.emissions == [[2, 0, 0]])
    #expect(made == 2)
    // The two kept: each gives its own
    #expect(memo.lattice(of: a) { made += 1; return lattice(9) }.emissions == [[1, 0, 0]])
    #expect(memo.lattice(of: b) { made += 1; return lattice(9) }.emissions == [[2, 0, 0]])
    #expect(made == 2)
    // The same keys typed to the end are another input
    #expect(memo.lattice(of: try typed("zoomdek", finished: true)) { made += 1; return lattice(3) }.emissions == [[3, 0, 0]])
    #expect(made == 3)
    #expect(memo.count == TaggerLatticeMemo.capacity)
    // The least recent (a) went
    #expect(memo.lattice(of: a) { made += 1; return lattice(4) }.emissions == [[4, 0, 0]])
    memo.removeAll()
    #expect(memo.count == 0)
}

@Test("識別層の格子は入力を交互に替えても、その入力から作り直したものと同じ", arguments: [["zoomdekaigiwosuru", "zoomdekaigiwosur"], ["ann2desusumemashou", "Mackidetameshimashita"]])
func theLatticeKeptIsTheLatticeOfItsInput(keys: [String]) throws {
    let identifier = try TaggerScriptIdentifier(modelDirectory: scriptModel, converter: KanaKanjiConverter.withDefaultDictionary(), naturalnessChecked: true)
    let inputs = try keys.map { try typed($0) }
    for input in inputs + inputs + inputs.reversed() + [inputs[0], inputs[0]] {
        let kept = identifier.rawLattice(for: input)
        let made = identifier.rawLattice(for: input, shape: identifier.shape(input))
        #expect(same(kept, made), "\(input.keys)")
    }
    identifier.forgetLattices()
    #expect(identifier.lattices.count == 0)
}

/// What inserting `elements` one at a time makes
private func oneAtATime(_ elements: [ComposingText.InputElement]) -> ComposingText {
    var text = ComposingText()
    for element in elements {
        text.insertAtCursorPosition([element])
    }
    return text
}

private func keyElements(_ keys: String, style: InputStyle = .mapped(id: .defaultRomanToKana)) -> [ComposingText.InputElement] {
    keys.map { .init(piece: .key(intention: KeyMap.h2zMap($0), input: $0, modifiers: $0.isUppercase ? [.shift] : []), inputStyle: style) }
}

private func direct(_ text: String) -> [ComposingText.InputElement] {
    text.map { .init(piece: .character($0), inputStyle: .direct) }
}

@Test("読みの文字列を一度に挿入しても一つずつ挿入したのと同じ: ローマ字、文字、ん、ハイフン、点、大文字、区切り")
func composingAtOnceIsComposingOneAtATime() {
    let separator = ComposingText.InputElement(piece: .compositionSeparator, inputStyle: .mapped(id: .defaultRomanToKana))
    let cases: [[ComposingText.InputElement]] = [
        keyElements("watashihagakuseidesu"),
        keyElements("kanzen"),
        keyElements("konnnichiha"),
        keyElements("nn"),
        keyElements("n"),
        keyElements("xtsu"),
        keyElements("ttt"),
        keyElements("a-ta-"),
        keyElements("1.1ha"),
        direct("zoom") + keyElements("dekaigi"),
        keyElements("anime-shon") + direct("GIF"),
        keyElements("anime-sho") + direct("ん") + direct("GIF"),
        keyElements("Node") + direct(".js") + keyElements("wotsukau"),
        keyElements("tokyo").enumerated().map { $0.offset == 0 ? .init(piece: .key(intention: nil, input: "t", modifiers: []), inputStyle: .mapped(id: .defaultRomanToKana)) : $0.element },
        keyElements("Kyouha"),
        direct("v1") + keyElements("tov2"),
        keyElements("kakikukeko", style: .roman2kana),
        keyElements("kan") + [separator],
        keyElements("kan") + [separator] + keyElements("a"),
        [separator] + keyElements("ka"),
        [],
    ]
    for elements in cases {
        let (once, each) = (SegmentsManager.composed(elements), oneAtATime(elements))
        #expect(once.input == each.input, "\(elements)")
        #expect(once.convertTarget == each.convertTarget, "\(elements)")
        #expect(once.convertTargetCursorPosition == each.convertTargetCursorPosition, "\(elements)")
    }
}

@MainActor
private func manager(typing keys: String) -> SegmentsManager {
    let manager = SegmentsManager(
        kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
        applicationDirectoryURL: freshTestLearningDirectory(),
        personalizationDirectoryURL: nil,
        context: .init(useZenzai: false, liveConversionEnabled: true, uppercaseStartsAlphabetInput: false, learnedScriptIdentification: false)
    )
    for key in keys {
        manager.insertAtCursorPosition(pieces: [.key(intention: KeyMap.h2zMap(key), input: key, modifiers: key.isUppercase ? [.shift] : [])], inputStyle: .roman2kana)
    }
    return manager
}

private func span(_ keys: String, _ range: Range<Int>, as word: String? = nil) -> LatinInputGuess.Span {
    .init(word: word ?? String(Array(keys)[range]), keys: range)
}

@MainActor
@Test("読みの文字列だけを作っても変換全体の文字列と同じ: 語の前の n、点、ハイフン、ローマ字に読む大文字、文節の切れ目", arguments: [0, 2, 5])
func theTextAloneIsTheTextOfTheWholeConversion(clauseMoves: Int) throws {
    // (keys, Latin words, capitals read as romaji, capitals left open)
    let cases: [(String, [Range<Int>], [Int], [Int])] = [
        ("zoomdekaigiwosuru", [0 ..< 4], [], []),
        ("animeshonGIFwotsukuru", [9 ..< 12], [], []),
        ("indexnohtmlwohiraku", [0 ..< 5], [], []),
        ("index.htmlwohiraku", [0 ..< 10], [], []),
        ("Node.jsdeugokasu", [0 ..< 7], [], []),
        ("3-2-1dehajimeru", [], [], []),
        ("e-mailwookuru", [0 ..< 6], [], []),
        ("Tokyonisumu", [], [0], []),
        ("KyouhaOgurasantoau", [], [0], [6]),
        ("OgurasanhaKanagawaken", [], [], [0, 10]),
        ("watashihagakuseidesu", [], [], []),
    ]
    var cut = 0
    for (keys, words, romajiCapitals, openCapitals) in cases {
        let manager = manager(typing: keys)
        for _ in 0 ..< clauseMoves {
            manager.editSegment(count: -1)
        }
        var segmentation = ScriptSegmentation()
        segmentation.latinWords = words.map { span(keys, $0) }
        segmentation.romajiCapitals = romajiCapitals
        segmentation.openCapitals = openCapitals
        let texts = try #require(manager.textAloneAndWhole(segmentation))
        #expect(texts.alone.convertTarget == texts.whole.convertTarget, "\(keys) clause moves \(clauseMoves)")
        #expect(texts.alone.input == texts.whole.input, "\(keys) clause moves \(clauseMoves)")
        #expect(texts.alone.convertTargetCursorPosition == texts.whole.convertTargetCursorPosition, "\(keys) clause moves \(clauseMoves)")
        if texts.alone.convertTargetCursorPosition < texts.alone.convertTarget.count {
            cut += 1
        }
    }
    // Moving the end of the clause cuts the text there
    #expect(clauseMoves == 0 ? cut == 0 : cut > 0)
}

private func key(_ text: String, _ kind: ChoiceScores.Kind = .judge) -> ChoiceScores.Key {
    .init(kind: kind, text: text)
}

@Test("全体の読みの点は文字列ごとに一度だけ求め、種類と文脈が違えば別。点がなければ覚えない")
func aScoreIsTakenOnceForEachText() {
    let scores = ChoiceScores()
    var runs = 0
    #expect(scores.score(key("あ")) { runs += 1; return 1.5 } == 1.5)
    #expect(scores.score(key("あ")) { runs += 1; return 9 } == 1.5)
    #expect(runs == 1)
    let model = URL(fileURLWithPath: "/model.gguf")
    #expect(scores.score(key("あ", .head)) { runs += 1; return 2 } == 2)
    #expect(scores.score(key("あ", .zenzai(leftSideContext: "", model: model))) { runs += 1; return 3 } == 3)
    #expect(scores.score(key("あ", .zenzai(leftSideContext: "前", model: model))) { runs += 1; return 4 } == 4)
    #expect(runs == 4)
    #expect(scores.score(key("い")) { runs += 1; return nil } == nil)
    #expect(scores.score(key("い")) { runs += 1; return 5 } == 5)
    #expect(runs == 6)
}

@Test("覚える点は最近使った 64 まで: 古いものから忘れ、使ったものは新しくなる")
func theScoresKeptAreBounded() {
    let scores = ChoiceScores()
    for index in 0 ..< ChoiceScores.capacity {
        _ = scores.score(key("\(index)")) { Float(index) }
    }
    // 0 used again: 1 is now the least recent
    #expect(scores.kept(key("0")) == 0)
    _ = scores.score(key("new")) { 100 }
    #expect(scores.count == ChoiceScores.capacity)
    #expect(scores.kept(key("0")) == 0)
    #expect(scores.kept(key("1")) == nil)
    #expect(scores.kept(key("new")) == 100)
}

@MainActor
@Test("入力を終えると、覚えた点と識別層の格子を忘れる: 確定でも取り消しでも")
func theInputEndingForgetsWhatWasKept() throws {
    for ends in ["commit", "stop"] {
        let manager = manager(typing: "zoomdekaigi")
        let identifier = try TaggerScriptIdentifier(modelDirectory: scriptModel, converter: KanaKanjiConverter.withDefaultDictionary(), naturalnessChecked: false)
        manager.scriptIdentifierOverride = identifier
        _ = identifier.rawLattice(for: try typed("zoomdekaigi"))
        _ = manager.choiceScores.score(key("ずーむ")) { 1 }
        #expect(manager.choiceScores.count == 1)
        #expect(identifier.lattices.count == 1)
        if ends == "commit" {
            _ = manager.commitMarkedText(inputState: .composing)
        } else {
            manager.stopComposition()
        }
        #expect(manager.choiceScores.count == 0, "\(ends)")
        #expect(identifier.lattices.count == 0, "\(ends)")
    }
}
