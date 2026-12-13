@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// The clauses before the one being converted are still in the marked text, not in the document, so the app's left
// context lacks them: the conversion of the clause is given them after the app's (as when → moves on, see
// `SegmentsManager.conversionContexts`), whichever key converts it. Shift+← / → on a clause after → once converted it
// with the app's context alone (うちます read as 撃ちます, without 文章を before it). Closed: no Zenzai, the converter's
// own clauses.

@MainActor
private final class ContextHost: InputSessionHost {
    /// What the app has on the left of the input (nil: no context)
    let left: String?
    /// The clauses before the one being converted, the clause being converted, and what is left after it
    var before = ""
    var focused = ""
    var rest = ""
    init(left: String?) { self.left = left }
    func insertText(_ text: String) {}
    func updateMarkedText(_ markedText: SegmentsManager.MarkedText) {
        let parts = Array(markedText)
        let focusedIndex = parts.firstIndex { $0.focus == .focused }
        self.before = parts.prefix(focusedIndex ?? 0).map(\.content).joined()
        self.focused = focusedIndex.map { parts[$0].content } ?? ""
        self.rest = focusedIndex.map { parts.dropFirst($0 + 1).map(\.content).joined() } ?? ""
    }
    func switchInputMode(_ language: InputLanguage) {}
    func candidateRow(forNumberKey number: Int) -> Int { number - 1 }
    func leftSideContext(maxCount: Int) -> String? { self.left.map { String($0.suffix(maxCount)) } }
    func rightSideContext(maxCount: Int) -> String? { nil }
}

/// What the app has on the left in the cells: some text, nothing, and no context at all
private let appLefts: [String?] = ["先週の会議で、", "", nil]

/// A key the cells press, as shown in a failure
enum ClauseKey: String, CustomStringConvertible {
    case right = "→", left = "←", shiftRight = "Shift+→", shiftLeft = "Shift+←"
    var description: String { self.rawValue }
    var event: KeyEventCore {
        let (code, modifiers): (UInt16, KeyEventCore.ModifierFlag) = switch self {
        case .right: (124, [])
        case .left: (123, [])
        case .shiftRight: (124, [.shift])
        case .shiftLeft: (123, [.shift])
        }
        return KeyEventCore(modifierFlags: modifiers, characters: nil, charactersIgnoringModifiers: nil, keyCode: code)
    }
}

@MainActor
private struct ClauseSession {
    static let converter = KanaKanjiConverter.withDefaultDictionary()
    let manager: SegmentsManager
    let session: InputSession
    let host: ContextHost
    /// The steps pressed so far, for a failure's message
    var steps: [String] = []

    init(left: String?) {
        self.manager = SegmentsManager(
            kanaKanjiConverter: Self.converter,
            applicationDirectoryURL: freshTestLearningDirectory(),
            personalizationDirectoryURL: nil,
            context: .init(useZenzai: false, liveConversionEnabled: true)
        )
        self.manager.resetLearningData()
        self.session = InputSession(segmentsManager: self.manager, settingsProvider: {
            InputSession.Settings(liveConversionEnabled: true, keyBindingStyle: .msIME, inputStyle: .mapped(id: .defaultRomanToKana))
        })
        self.host = ContextHost(left: left)
        self.session.host = self.host
        for character in "nihongodekakaretabunshouwouchimasu." {
            let text = String(character)
            _ = self.session.handle(KeyEventCore(modifierFlags: [], characters: text, charactersIgnoringModifiers: text, keyCode: 0))
        }
        _ = self.session.handle(KeyEventCore(modifierFlags: [], characters: " ", charactersIgnoringModifiers: " ", keyCode: 49))
    }

    mutating func press(_ key: ClauseKey) {
        #expect(self.session.handle(key.event))
        self.steps.append("\(key) → \(self.host.before)[\(self.host.focused)]\(self.host.rest)")
    }

    /// The app's left context as the conversion reads it: its last line, without the spaces it starts with
    var appLeft: String? {
        self.manager.getCleanLeftSideContext(maxCount: SegmentsManager.ContextLength.conversion)
    }

    /// The conversion of the clause just made was given the clauses before it after the app's left context, as words of
    /// the same sentence (see `ConversionContexts.precedingWords`), and the app's alone as the app's
    func expectContextIsTheClausesBefore(_ after: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let contexts = self.manager.lastConversionContexts
        let expected = self.host.before.isEmpty ? self.appLeft : (self.appLeft ?? "") + self.host.before
        let given = contexts.flatMap { $0.left == nil && $0.precedingWords.isEmpty ? nil : ($0.left ?? "") + $0.precedingWords.map(\.word).joined() }
        #expect(given == expected, "after \(after): \(self.steps)", sourceLocation: sourceLocation)
        #expect(contexts?.appLeft == self.appLeft, "\(self.steps)", sourceLocation: sourceLocation)
    }

    /// → until the clause being converted is the last one
    mutating func moveToTheLastClause() {
        for _ in 0 ..< 20 where !self.host.rest.isEmpty {
            self.press(.right)
            // → converts what is left after the clauses moved past with them as context
            self.expectContextIsTheClausesBefore("→")
        }
        #expect(self.host.rest.isEmpty && !self.host.before.isEmpty, "\(self.steps)")
    }
}

@MainActor
@Test("最後の文節で Shift+→（端から 1 文字に戻る）、Shift+→ で元の長さまで伸ばす: 変換には前の文節が文脈として渡る", arguments: appLefts.indices)
func lastClauseWrappedAndExtendedIsConvertedAfterTheClausesBefore(left: Int) {
    var clauses = ClauseSession(left: appLefts[left])
    clauses.moveToTheLastClause()
    let last = clauses.host.focused
    clauses.press(.shiftRight)
    #expect(!clauses.host.rest.isEmpty, "the clause wraps to its first character: \(clauses.steps)")
    clauses.expectContextIsTheClausesBefore("Shift+→ (wrap)")
    for _ in 0 ..< 20 where !clauses.host.rest.isEmpty {
        clauses.press(.shiftRight)
        clauses.expectContextIsTheClausesBefore("Shift+→")
    }
    #expect(clauses.host.rest.isEmpty, "\(clauses.steps)")
    #expect(clauses.host.focused.count == last.count, "\(clauses.steps)")
}

@MainActor
@Test("最後の文節で Shift+←: 縮めた文節の変換には前の文節が文脈として渡る", arguments: appLefts.indices)
func lastClauseShortenedIsConvertedAfterTheClausesBefore(left: Int) {
    var clauses = ClauseSession(left: appLefts[left])
    clauses.moveToTheLastClause()
    clauses.press(.shiftLeft)
    #expect(!clauses.host.rest.isEmpty, "\(clauses.steps)")
    clauses.expectContextIsTheClausesBefore("Shift+←")
    clauses.press(.shiftLeft)
    clauses.expectContextIsTheClausesBefore("Shift+← twice")
}

@MainActor
@Test("途中の文節で Shift+→ と Shift+←: どちらの変換にも前の文節が文脈として渡る", arguments: appLefts.indices, [ClauseKey.shiftRight, ClauseKey.shiftLeft])
func middleClauseResizedIsConvertedAfterTheClausesBefore(left: Int, key: ClauseKey) {
    var clauses = ClauseSession(left: appLefts[left])
    clauses.press(.right)
    clauses.expectContextIsTheClausesBefore("→")
    #expect(!clauses.host.before.isEmpty && !clauses.host.rest.isEmpty, "a middle clause: \(clauses.steps)")
    clauses.press(key)
    #expect(!clauses.host.before.isEmpty, "\(clauses.steps)")
    clauses.expectContextIsTheClausesBefore("\(key)")
    clauses.press(key)
    clauses.expectContextIsTheClausesBefore("\(key) twice")
}

@MainActor
@Test("先頭の文節で Shift+→ と Shift+←: 前の文節はなく、変換の文脈はアプリの左の文脈のまま", arguments: appLefts.indices, [ClauseKey.shiftRight, ClauseKey.shiftLeft])
func firstClauseResizedIsConvertedAfterTheAppsContextAlone(left: Int, key: ClauseKey) {
    var clauses = ClauseSession(left: appLefts[left])
    clauses.press(key)
    #expect(clauses.host.before.isEmpty, "\(clauses.steps)")
    #expect(clauses.manager.lastConversionContexts?.left == clauses.appLeft, "\(clauses.steps)")
    clauses.expectContextIsTheClausesBefore("\(key)")
}

/// Back with ← before the clause is resized: from the clause after (the clauses after it kept), and back again to the
/// clause ← moved back from (kept as it was, not converted again)
private let movedBack: [[ClauseKey]] = [[.right, .right, .left], [.right, .right, .left, .right]]

@MainActor
@Test("→ で進んで ← で戻った（後ろの文節を覚えている）あとの Shift+→: 変換には前の文節が文脈として渡る", arguments: appLefts.indices, movedBack.indices)
func clauseResizedAfterMovingBackIsConvertedAfterTheClausesBefore(left: Int, moves: Int) {
    var clauses = ClauseSession(left: appLefts[left])
    for key in movedBack[moves] {
        clauses.press(key)
    }
    #expect(!clauses.host.before.isEmpty, "\(clauses.steps)")
    clauses.press(.shiftRight)
    #expect(!clauses.host.before.isEmpty, "\(clauses.steps)")
    clauses.expectContextIsTheClausesBefore("Shift+→ after ←")
}
