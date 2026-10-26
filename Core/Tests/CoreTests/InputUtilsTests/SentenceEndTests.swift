@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// Where a sentence ends (`SentenceEnd`), and those that ask it: the wait before the thorough conversion, the
// continuation's sentences.

/// The app's models when they are built in the repository (see `EvaluationModels`)
private let models = EvaluationModels(
    repository: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(),
    environment: [:]
)

/// Keys typed, and whether a sentence is done after the last of them
private struct TypedInput {
    var name: String
    var events: [KeyEventCore]
    var done: Bool

    init(_ name: String, _ events: [KeyEventCore], done: Bool) {
        self.name = name
        self.events = events
        self.done = done
    }
}

@MainActor
private final class Host: InputSessionHost {
    var inserted: [String] = []
    func insertText(_ text: String) { self.inserted.append(text) }
    func updateMarkedText(_ markedText: SegmentsManager.MarkedText) {}
    func switchInputMode(_ language: InputLanguage) {}
    func candidateRow(forNumberKey number: Int) -> Int { number - 1 }
    func leftSideContext(maxCount: Int) -> String? { "" }
    func rightSideContext(maxCount: Int) -> String? { nil }
}

/// Where a sentence is done at the end of a text: every mark in full width, half width and half-width kana, the closing
/// brackets after it counted with the sentence, the Latin period only at the end or before whitespace or a bracket
@Test(arguments: [
    ("きょうはいいてんきです。", true),
    ("きょうはいいてんきです．", true),
    ("ｷｮｳﾊｲｲﾃﾝｷﾃﾞｽ｡", true),
    ("ほんとうですか？", true),
    ("ほんとうですか?", true),
    ("すごい！", true),
    ("すごい!", true),
    ("「です。」", true),
    ("（です。）", true),
    ("(です。)", true),
    ("『「です！」』", true),
    // The straight quotation mark does not say whether it opens or closes, so it is not counted as a closing one
    ("He said \"Stop.\"", false),
    ("He said “Stop.”", true),
    ("I see.", true),
    ("v1.", true),
    ("です。。。", true),
    ("きょうはいいてんきです", false),
    ("きょうは、", false),
    ("（きょう）", false),
    ("」", false),
    ("。あ", false),
    ("です…", false),
    ("", false)
])
func whereASentenceIsDone(text: String, expected: Bool) {
    #expect(SentenceEnd.isDone(text) == expected)
}

/// A mark with what follows it: the Latin period is an end only before whitespace, a closing bracket or the end
@Test(arguments: [
    ("。", "次", true), ("．", "次", true), ("？", "次", true), ("?", "a", true), ("！", "次", true), ("!", "a", true), ("｡", "ﾂ", true),
    (".", " ", true), (".", "\n", true), (".", "）", true), (".", ")", true), (".", "」", true),
    (".", "5", false), (".", "g", false), (".", "次", false), (".", ".", false),
    ("、", " ", false), ("…", " ", false), ("」", " ", false), ("a", " ", false)
])
func aMarkBeforeWhatFollows(mark: String, next: String, expected: Bool) {
    #expect(SentenceEnd.ends(Character(mark), before: Character(next)) == expected)
    // The text before `next`, as the long input's cut asks it
    #expect(SentenceEnd.isDone("まえ" + mark, before: Character(next)) == expected)
}

@Test func theLatinPeriodAtTheEndOfTheText() {
    #expect(SentenceEnd.ends(".", before: nil))
    #expect(SentenceEnd.isDone("3.5") == false)
    #expect(SentenceEnd.isDone("e.g.", before: " "))
    #expect(SentenceEnd.isDone("example.", before: "c") == false)
}

/// The continuation splits a context into sentences where `SentenceEnd` says they end
@Test func theContinuationSplitsWhereSentencesEnd() {
    #expect(ContinuationPrompt.sentences(in: "です．次です。") == ["です．", "次です。"])
    #expect(ContinuationPrompt.sentences(in: "v1.2 です。") == ["v1.2 です。"])
}

/// The wait before the thorough conversion follows that one answer: none once a sentence is done
@MainActor
@Test(arguments: ["です。", "です．", "ですか？", "ですか?", "すごい！", "すごい!", "「です。」", "(です。)", "です", "です、", "。あ", ""])
func theWaitBeforeTheThoroughConversion(reading: String) {
    #expect(InputSession.thoroughConversionDelay(afterTyping: reading) == (SentenceEnd.isDone(reading) ? 0 : InputSession.thoroughConversionDelay))
}

/// What the session asks its scheduler for after the last key of each input, with half-width symbols off and on: no
/// wait where the reading typed ends a sentence, whichever width the key made its mark in, and the ordinary wait
/// elsewhere. Both periods are typed, 。 by the key and ． by Option with it, so the punctuation style is left as it is:
/// that setting is one for every test process running, and a test that changed it would change what the others type
@MainActor
@Test(.enabled(if: models.hasZenzai))
func theSessionAsksWithTheWaitOfWhatWasTyped() {
    func plain(_ keys: String) -> [KeyEventCore] {
        keys.map { character in
            let text = String(character)
            return KeyEventCore(modifierFlags: character.isUppercase ? [.shift] : [], characters: text, charactersIgnoringModifiers: text.lowercased(), keyCode: 0)
        }
    }
    let optionPeriod = KeyEventCore(modifierFlags: [.option], characters: "≥", charactersIgnoringModifiers: ".", keyCode: 0)
    let inputs: [TypedInput] = [
        TypedInput("desu.", plain("desu."), done: true),
        TypedInput("desu Option-.", plain("desu") + [optionPeriod], done: true),
        TypedInput("desuka?", plain("desuka?"), done: true),
        TypedInput("sugoi!", plain("sugoi!"), done: true),
        TypedInput("[desu.]", plain("[desu.]"), done: true),
        TypedInput("(desu.)", plain("(desu.)"), done: true),
        TypedInput("[desuka?]", plain("[desuka?]"), done: true),
        TypedInput("Hello.", plain("Hello."), done: true),
        TypedInput("desu...", plain("desu..."), done: true),
        TypedInput("[desu Option-.]", plain("[desu") + [optionPeriod] + plain("]"), done: true),
        TypedInput("desu", plain("desu"), done: false),
        TypedInput("desu,", plain("desu,"), done: false),
        TypedInput("[desu]", plain("[desu]"), done: false),
        TypedInput("desu.ka", plain("desu.ka"), done: false),
        TypedInput("v1.2", plain("v1.2"), done: false)
    ]
    for half in [false, true] {
        for input in inputs {
            let manager = SegmentsManager(
                kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
                applicationDirectoryURL: freshTestLearningDirectory(),
                personalizationDirectoryURL: nil,
                // With Zenzai the thorough conversion is wanted; no pause is run here, so none is made
                context: .init(
                    useZenzai: true,
                    resourcesDirectoryURL: models.resourcesDirectoryURL,
                    liveConversionEnabled: true,
                    zenzaiWeightURL: models.zenzaiWeightURL,
                    supplementaryDictionaryURL: models.supplementaryDictionaryURL
                )
            )
            let pauses = TypingPauses()
            let session = InputSession(segmentsManager: manager, settingsProvider: {
                InputSession.Settings(liveConversionEnabled: true, keyBindingStyle: .msIME, inputStyle: .mapped(id: .defaultRomanToKana), typeHalfWidthSymbols: half)
            }, typingPauseScheduler: pauses.scheduler)
            let host = Host()
            session.host = host
            for event in input.events {
                _ = session.handle(event)
            }
            let reading = manager.convertTarget
            #expect(SentenceEnd.isDone(reading) == input.done, "\(input.name), half-width symbols \(half): reading \(reading)")
            let expected = input.done ? 0 : InputSession.thoroughConversionDelay
            #expect(pauses.scheduler.isPending && pauses.lastDelay == expected, "\(input.name), half-width symbols \(half): reading \(reading), asked \(String(describing: pauses.lastDelay))")
            session.deactivate()
        }
    }
}
