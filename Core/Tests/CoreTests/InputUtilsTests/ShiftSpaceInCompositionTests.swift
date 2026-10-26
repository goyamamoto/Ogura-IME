#if canImport(ContinuationMLX)
import ContinuationMLX
#endif
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// Shift+Space while a reading is being typed in Japanese types a space into it, not converted: a model number, a phone
// number, a name written with a space, in one composition. One key for each width, whatever Space's width setting is:
// Shift+Space is the half-width space, with nothing typed too, and Ctrl+Shift+Space the full-width one; Option+Space is
// the space of the setting's width (what Space types with nothing typed). Space alone follows the setting with nothing
// typed and converts a reading, and Shift+Space on the candidates is the candidate before. MS-IME and ATOK convert a
// reading with Shift+Space as with Space (their half-width space typed into a composition is Ctrl+Space, which macOS
// takes for itself), so nothing they do is lost: Space converts. Ctrl+Shift+Space is MS-IME's key for the full-width
// space (and the macOS input method's with its Windows-like keys), Option+Space the macOS input method's key for a space
// typed into a reading. Ctrl+Shift+Space types only into a reading: under it macOS takes no insertion of a single
// character from an input method, so with nothing typed the key is the app's, and on the candidates it does nothing.

private func spaceKey(_ flags: KeyEventCore.ModifierFlag = []) -> KeyEventCore {
    KeyEventCore(modifierFlags: flags, characters: " ", charactersIgnoringModifiers: " ", keyCode: 49)
}

// What the state machine answers, in a few fixed words
// swiftlint:disable:next cyclomatic_complexity
private func described(_ answer: (ClientAction, ClientActionCallback)) -> String {
    let action = switch answer.0 {
    case .appendPieceToMarkedText(let pieces): "type[\(pieces.inputString(preferIntention: true))]"
    case .appendToMarkedText(let text): "append[\(text)]"
    case .insertWithoutMarkedText(let text): "insert[\(text)]"
    case .commitMarkedTextAndAppendPieceToMarkedText(let pieces): "commit+type[\(pieces.inputString(preferIntention: true))]"
    case .enterCandidateSelectionMode: "candidates"
    case .enterFirstCandidatePreviewMode: "preview"
    case .selectPrevCandidate: "previous"
    case .selectNextCandidate: "next"
    case .fallthrough: "app"
    case .consume: "consume"
    default: "other"
    }
    let callback = switch answer.1 {
    case .fallthrough: ""
    case .transition(let state): "→\(state)"
    default: "→other"
    }
    return action + callback
}

/// One cell of the table: the state, the input language, the modifiers held with Space, the width Space's setting and
/// Shift give (see `UserAction.getUserAction`), live conversion, and what the key does
private struct SpaceCell: CustomStringConvertible, Sendable {
    var state: InputState
    var language: InputLanguage = .japanese
    var modifiers: KeyEventCore.ModifierFlag = [.shift]
    var fullWidth = false
    var live = true
    var expect: String
    var description: String {
        "\(self.state) \(self.language) modifiers \(self.modifiers.rawValue) full \(self.fullWidth) live \(self.live)"
    }
}

private let spaceCells: [SpaceCell] = [
    // A reading being typed in Japanese, Shift held: a half-width space is typed and typing goes on. Half-width
    // whatever width the action carries (Shift+Space's is half-width always, see `spaceKeysAreOneForEachWidth`)
    SpaceCell(state: .composing, expect: "type[ ]"),
    SpaceCell(state: .composing, live: false, expect: "type[ ]"),
    SpaceCell(state: .composing, fullWidth: true, expect: "type[ ]"),
    SpaceCell(state: .composing, fullWidth: true, live: false, expect: "type[ ]"),
    // Without Shift it converts
    SpaceCell(state: .composing, modifiers: [], fullWidth: true, expect: "candidates→selecting"),
    SpaceCell(state: .composing, modifiers: [], fullWidth: true, live: false, expect: "preview→previewing"),
    // In English it types a space, with Shift or not
    SpaceCell(state: .composing, language: .english, expect: "append[ ]"),
    SpaceCell(state: .composing, language: .english, modifiers: [], expect: "append[ ]"),
    // Once converted, Shift+Space is not a space: the candidates open, and on them it is the candidate before
    SpaceCell(state: .previewing, live: false, expect: "candidates→selecting"),
    SpaceCell(state: .selecting, expect: "previous"),
    SpaceCell(state: .selecting, modifiers: [], fullWidth: true, expect: "next"),
    // Nothing being typed: the space goes in directly
    SpaceCell(state: .none, expect: "insert[ ]"),
    SpaceCell(state: .none, modifiers: [], fullWidth: true, expect: "insert[　]"),
    SpaceCell(state: .none, language: .english, expect: "insert[ ]"),
    // With Option or Command the key is the app's
    SpaceCell(state: .composing, modifiers: [.shift, .option], expect: "app"),
    SpaceCell(state: .composing, modifiers: [.shift, .command], expect: "app")
]

@Test("Space の表: 日本語で打っている途中の Shift+Space は空白を打つ。ほかの状態では空白が入るか候補を移り、Shift なしは変換する", arguments: spaceCells.indices, [Config.KeyBindingStyle.Value.msIME, .macOS])
func shiftSpaceTable(row: Int, style: Config.KeyBindingStyle.Value) {
    let cell = spaceCells[row]
    let answer = cell.state.event(
        eventCore: spaceKey(cell.modifiers),
        userAction: .space(prefersFullWidthWhenInput: cell.fullWidth),
        inputLanguage: cell.language,
        liveConversionEnabled: cell.live,
        keyBindingStyle: style
    )
    #expect(described(answer) == cell.expect, "\(cell)")
}

/// Ctrl+Shift+Space as the keyboard sends it
private let fullWidthSpaceKey = KeyEventCore(modifierFlags: [.control, .shift], characters: " ", charactersIgnoringModifiers: " ", keyCode: 49)
/// Option+Space as the keyboard sends it (the no-break space as its character)
private let settingSpaceKey = KeyEventCore(modifierFlags: [.option], characters: "\u{00A0}", charactersIgnoringModifiers: " ", keyCode: 49)
/// The space of Space's setting, which Option+Space types (the setting is read from the preferences, not set here)
private var settingSpace: String { Config.TypeHalfSpace().value ? " " : "　" }

@Test("キーの割り当て: Shift+Space は半角、Ctrl+Shift+Space は全角（どちらも設定によらない）。Space と Option+Space が設定に従う")
func spaceKeysAreOneForEachWidth() {
    for style in [Config.KeyBindingStyle.Value.msIME, .macOS] {
        func action(_ event: KeyEventCore, _ language: InputLanguage = .japanese) -> UserAction {
            UserAction.getUserAction(eventCore: event, inputLanguage: language, keyBindingStyle: style)
        }
        for language in [InputLanguage.japanese, .english] {
            if case .space(prefersFullWidthWhenInput: false) = action(spaceKey([.shift]), language) {} else {
                Issue.record("Shift+Space \(language) \(style): \(action(spaceKey([.shift]), language))")
            }
            // Space alone: the setting's width (the setting is read from the preferences, not set here)
            if case .space(prefersFullWidthWhenInput: let full) = action(spaceKey(), language) {
                #expect(full == !Config.TypeHalfSpace().value)
            } else {
                Issue.record("Space \(language) \(style): \(action(spaceKey(), language))")
            }
        }
        if case .input(let pieces) = action(fullWidthSpaceKey) {
            #expect(UserAction.typedSpace(in: pieces) == "　" && pieces.inputString(preferIntention: true) == "　")
        } else {
            Issue.record("Ctrl+Shift+Space \(style): \(action(fullWidthSpaceKey))")
        }
        // Option+Space: the setting's width, as a character typed; in English it is Space with Option, the app's
        if case .input(let pieces) = action(settingSpaceKey) {
            #expect(UserAction.typedSpace(in: pieces) == settingSpace)
        } else {
            Issue.record("Option+Space \(style): \(action(settingSpaceKey))")
        }
        if case .space = action(settingSpaceKey, .english) {} else {
            Issue.record("Option+Space english \(style): \(action(settingSpaceKey, .english))")
        }
        // In English Ctrl+Shift+Space stays the app's, and Ctrl+Space is not Ogura's in either language. With
        // another modifier the two keys are not the keys that type a space
        let others = [
            (fullWidthSpaceKey, InputLanguage.english), (spaceKey([.control]), .japanese), (spaceKey([.control]), .english),
            (spaceKey([.control, .shift, .option]), .japanese), (spaceKey([.control, .option]), .japanese)
        ]
        for (event, language) in others {
            if case .unknown = action(event, language) {} else {
                Issue.record("\(event.modifierFlags.rawValue) \(language) \(style): \(action(event, language))")
            }
        }
        if case .space = action(spaceKey([.option, .shift])) {} else {
            Issue.record("Option+Shift+Space \(style): \(action(spaceKey([.option, .shift])))")
        }
        #expect(UserAction.typedSpace(in: [.character(" ")]) == " " && UserAction.typedSpace(in: [.character("　"), .character("　")]) == nil)
        #expect(UserAction.typedSpace(in: [.character("a")]) == nil && UserAction.typedSpace(in: []) == nil)
    }
}

/// The keys that type a space in each state: what Option+Space's space does, and Ctrl+Shift+Space's (□ the space)
private struct TypedSpaceCell: Sendable {
    var state: InputState
    var live: Bool
    var option: String
    var control: String
}

private let typedSpaceCells: [TypedSpaceCell] = [
    // Nothing being typed: it goes in directly, as Space's space does; Ctrl+Shift+Space is the app's
    TypedSpaceCell(state: .none, live: true, option: "insert[□]", control: "app"),
    // Into a reading being typed, typing going on
    TypedSpaceCell(state: .composing, live: true, option: "type[□]", control: "type[□]"),
    TypedSpaceCell(state: .composing, live: false, option: "type[□]", control: "type[□]"),
    // A conversion shown is committed first and the space starts what is typed next, as with any key that types;
    // Ctrl+Shift+Space does nothing
    TypedSpaceCell(state: .previewing, live: false, option: "commit+type[□]→composing", control: "consume"),
    TypedSpaceCell(state: .selecting, live: true, option: "commit+type[□]→composing", control: "consume")
]

/// The keys that type a space: Ctrl+Shift+Space (full-width) and Option+Space with each width its setting gives
private struct TypedSpaceKey: Sendable {
    var name: String
    var event: KeyEventCore
    var space: String
}

private let typedSpaceKeys = [
    TypedSpaceKey(name: "Ctrl+Shift+Space", event: fullWidthSpaceKey, space: "　"),
    TypedSpaceKey(name: "Option+Space", event: settingSpaceKey, space: "　"),
    TypedSpaceKey(name: "Option+Space", event: settingSpaceKey, space: " ")
]

@Test("空白を打つキー（Ctrl+Shift+Space、Option+Space）の表: 読みの途中では読みに入る。ほかの状態では、Option+Space はそのまま（変換中は確定してから）入り、Ctrl+Shift+Space は何も打っていなければアプリに渡り、変換中は何もしない", arguments: typedSpaceCells.indices, typedSpaceKeys.indices)
func typedSpaceTable(row: Int, key: Int) {
    let cell = typedSpaceCells[row]
    let typing = typedSpaceKeys[key]
    for style in [Config.KeyBindingStyle.Value.msIME, .macOS] {
        let answer = cell.state.event(
            eventCore: typing.event,
            userAction: .input(UserAction.typedSpace(fullWidth: typing.space == "　")),
            inputLanguage: .japanese,
            liveConversionEnabled: cell.live,
            keyBindingStyle: style
        )
        let expect = typing.event.modifierFlags.contains(.control) ? cell.control : cell.option
        #expect(described(answer) == expect.replacingOccurrences(of: "□", with: typing.space), "\(typing.name) \(cell.state) live \(cell.live) \(style)")
    }
}

/// The digit keys' codes, as the keyboard sends them
private let digitKeyCodes: [Character: UInt16] = ["1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29]

// The key of one character of a script of keys: ␣ Shift+Space, □ Ctrl+Shift+Space, ◇ Option+Space, 変 Space, ⏎ Enter, ⌫ Backspace, ⎋ Esc, ← →, ◀ ▶ with
// Shift, 英 and か the input mode keys, ⑥–⑩ F6–F10; a letter, digit or mark is its key (a capital with Shift)
// swiftlint:disable:next cyclomatic_complexity
private func scriptKey(_ character: Character) -> KeyEventCore {
    func code(_ keyCode: UInt16, _ flags: KeyEventCore.ModifierFlag = [], _ characters: String? = nil) -> KeyEventCore {
        KeyEventCore(modifierFlags: flags, characters: characters, charactersIgnoringModifiers: characters, keyCode: keyCode)
    }
    switch character {
    case "␣": return spaceKey([.shift])
    case "□": return fullWidthSpaceKey
    case "◇": return settingSpaceKey
    case "変": return spaceKey()
    case "⏎": return code(0x24, [], "\r")
    case "⌫": return code(51)
    case "⎋": return code(53)
    case "←": return code(123)
    case "→": return code(124)
    case "◀": return code(123, [.shift])
    case "▶": return code(124, [.shift])
    case "英": return code(102)
    case "か": return code(104)
    case "⑥": return code(97)
    case "⑦": return code(98)
    case "⑧": return code(100)
    case "⑨": return code(101)
    case "⑩": return code(109)
    default:
        let text = String(character)
        return KeyEventCore(
            modifierFlags: character.isUppercase ? [.shift] : [],
            characters: text,
            charactersIgnoringModifiers: text.lowercased(),
            keyCode: digitKeyCodes[character] ?? 0
        )
    }
}

@MainActor
private func press(_ script: String, on session: InputSession) {
    for character in script {
        _ = session.handle(scriptKey(character))
    }
}

/// How many times `space` is in `text`
private func count(of space: Character, in text: String) -> Int {
    text.filter { $0 == space }.count
}

/// Typing with the dictionary alone (no Zenzai), where what is shown without live conversion is the kana as typed
@MainActor
@Suite("入力途中の Shift+Space")
struct ShiftSpaceInCompositionTests {
    private static let converter = KanaKanjiConverter.withDefaultDictionary()

    private func makeSession(liveConversion: Bool, keyBindingStyle: Config.KeyBindingStyle.Value = .msIME) -> (InputSession, InputSessionTests.RecordingHost) {
        let manager = SegmentsManager(
            kanaKanjiConverter: Self.converter,
            applicationDirectoryURL: freshTestLearningDirectory(),
            personalizationDirectoryURL: nil,
            context: .init(useZenzai: false, liveConversionEnabled: liveConversion)
        )
        // The converter is shared for speed: each session starts with nothing learned, whatever earlier tests committed
        manager.resetLearningData()
        let settings = InputSession.Settings(liveConversionEnabled: liveConversion, keyBindingStyle: keyBindingStyle, inputStyle: .mapped(id: .defaultRomanToKana))
        let session = InputSession(segmentsManager: manager, settingsProvider: { settings })
        let host = InputSessionTests.RecordingHost()
        session.host = host
        return (session, host)
    }

    @Test("読みの途中で Shift+Space を押すと半角の空白が入り、変換も確定もされない。Enter でそのまま確定する", arguments: [Config.KeyBindingStyle.Value.msIME, .macOS])
    func typesASpaceIntoTheReading(style: Config.KeyBindingStyle.Value) {
        let (session, host) = self.makeSession(liveConversion: false, keyBindingStyle: style)
        press("satou␣", on: session)
        #expect(host.markedText == "さとう ")
        #expect(session.inputState == .composing)
        #expect(host.inserted.isEmpty, "\(host.inserted)")
        press("hanako", on: session)
        #expect(host.markedText == "さとう はなこ")
        #expect(session.inputState == .composing)
        press("⏎", on: session)
        #expect(host.inserted == ["さとう はなこ"])
        #expect(session.inputState == .none)
    }

    @Test("何も打っていないとき: Shift+Space は半角、Space は設定の幅の空白がそのまま入り、Ctrl+Shift+Space はアプリに渡る")
    func nothingTypedGoesInDirectly() {
        let (session, host) = self.makeSession(liveConversion: true)
        press("␣", on: session)
        #expect(host.inserted == [" "])
        #expect(!session.handle(fullWidthSpaceKey))
        #expect(host.inserted == [" "])
        #expect(host.markedText.isEmpty && session.inputState == .none)
        press("変", on: session)
        #expect(host.inserted == [" ", Config.TypeHalfSpace().value ? " " : "　"])
        #expect(host.markedText.isEmpty && session.inputState == .none)
    }

    @Test("読みの途中で Ctrl+Shift+Space を押すと全角の空白が入り、変換も確定もされない。Enter でそのまま確定する", arguments: [Config.KeyBindingStyle.Value.msIME, .macOS])
    func typesAFullWidthSpaceIntoTheReading(style: Config.KeyBindingStyle.Value) {
        let (session, host) = self.makeSession(liveConversion: false, keyBindingStyle: style)
        press("satou□", on: session)
        #expect(host.markedText == "さとう　")
        #expect(session.inputState == .composing)
        #expect(host.inserted.isEmpty, "\(host.inserted)")
        press("hanako", on: session)
        #expect(host.markedText == "さとう　はなこ")
        press("⌫⌫⌫⌫", on: session)
        #expect(host.markedText == "さとう")
        press("□hanako⏎", on: session)
        #expect(host.inserted == ["さとう　はなこ"])
        #expect(session.inputState == .none)
    }

    @Test("変換しても全角の空白は打ったまま 1 つ残り、半角にはならない", arguments: ["satou□hanako", "toukyou□oosaka", "kyouha□iitenkidesu"])
    func theFullWidthSpaceStaysThroughConversion(keys: String) {
        let (session, host) = self.makeSession(liveConversion: true)
        press(keys, on: session)
        #expect(count(of: "　", in: host.markedText) == 1 && count(of: " ", in: host.markedText) == 0, "\(host.markedText)")
        press("変", on: session)
        #expect(count(of: "　", in: host.markedText) == 1 && count(of: " ", in: host.markedText) == 0, "\(host.markedText)")
        press("⏎", on: session)
        let committed = host.inserted.joined()
        #expect(count(of: "　", in: committed) == 1 && count(of: " ", in: committed) == 0, "\(committed)")
    }

    @Test("候補を選んでいる間の Ctrl+Shift+Space: 何もしない（アプリにも渡らず、確定もされない）")
    func onTheCandidatesTheFullWidthSpaceDoesNothing() {
        let (session, host) = self.makeSession(liveConversion: true)
        press("ki変", on: session)
        #expect(session.inputState == .selecting)
        let chosen = host.markedText
        #expect(session.handle(fullWidthSpaceKey))
        #expect(host.inserted.isEmpty && host.markedText == chosen && session.inputState == .selecting)
        press("⏎", on: session)
        #expect(host.inserted == [chosen])
        #expect(host.markedText.isEmpty && session.inputState == .none)
    }

    @Test("Option+Space は Space が入れる幅の空白を打つ: 何も打っていなければそのまま入り、読みの途中では変換せずに読みに入り、候補を選んでいる間は確定してから入る")
    func optionSpaceTypesTheSettingsSpace() {
        let (session, host) = self.makeSession(liveConversion: false)
        let space = settingSpace
        press("◇", on: session)
        #expect(host.inserted == [space] && host.markedText.isEmpty && session.inputState == .none)
        press("変", on: session)
        #expect(host.inserted == [space, space], "Space types the same space: \(host.inserted)")
        host.inserted = []
        press("satou◇", on: session)
        #expect(host.markedText == "さとう" + space && session.inputState == .composing && host.inserted.isEmpty)
        press("hanako", on: session)
        #expect(host.markedText == "さとう" + space + "はなこ")
        press("⏎", on: session)
        #expect(host.inserted == ["さとう" + space + "はなこ"] && session.inputState == .none)
        host.inserted = []
        press("satou変変", on: session)
        #expect(session.inputState == .selecting)
        let chosen = host.markedText
        press("◇", on: session)
        #expect(host.inserted == [chosen] && host.markedText == space && session.inputState == .composing)
        press("⏎", on: session)
        #expect(host.inserted == [chosen, space] && host.markedText.isEmpty && session.inputState == .none)
    }

    @Test("変換しても Option+Space の空白は打ったまま 1 つ残る", arguments: ["satou◇hanako", "toukyou◇oosaka", "kyouha◇iitenkidesu"])
    func theSettingsSpaceStaysThroughConversion(keys: String) {
        let (session, host) = self.makeSession(liveConversion: true)
        let (space, other): (Character, Character) = settingSpace == " " ? (" ", "　") : ("　", " ")
        press(keys, on: session)
        #expect(count(of: space, in: host.markedText) == 1 && count(of: other, in: host.markedText) == 0, "\(host.markedText)")
        press("変", on: session)
        #expect(count(of: space, in: host.markedText) == 1 && count(of: other, in: host.markedText) == 0, "\(host.markedText)")
        press("⏎", on: session)
        let committed = host.inserted.joined()
        #expect(count(of: space, in: committed) == 1 && count(of: other, in: committed) == 0, "\(committed)")
    }

    @Test("英数モードの Ctrl+Shift+Space と Option+Space、どのモードでも Ctrl+Space と Option+Shift+Space は、Ogura のキーではない")
    func otherSpacesAreNotOguras() {
        let (session, host) = self.makeSession(liveConversion: true)
        #expect(!session.handle(spaceKey([.control])))
        #expect(!session.handle(spaceKey([.option, .shift])))
        press("英", on: session)
        #expect(!session.handle(fullWidthSpaceKey))
        #expect(!session.handle(settingSpaceKey))
        #expect(!session.handle(spaceKey([.control])))
        #expect(!session.handle(spaceKey([.option, .shift])))
        #expect(host.inserted.isEmpty && host.markedText.isEmpty, "\(host.inserted) \(host.markedText)")
    }

    @Test("打った空白は BackSpace で 1 つ消える")
    func backspaceTakesTheSpaceAway() {
        let (session, host) = self.makeSession(liveConversion: false)
        press("satou␣", on: session)
        #expect(host.markedText == "さとう ")
        press("⌫", on: session)
        #expect(host.markedText == "さとう")
        press("⌫", on: session)
        #expect(host.markedText == "さと")
    }

    @Test("空白の前で終わった n は「ん」になる（かん じ）")
    func nBeforeTheSpaceIsN() {
        let (session, host) = self.makeSession(liveConversion: false)
        press("kan␣ji", on: session)
        #expect(host.markedText == "かん じ")
        press("⏎", on: session)
        #expect(host.inserted == ["かん じ"])
    }

    @Test("読みの中にカーソルを戻して Shift+Space を押すと、そこに空白が入る")
    func typesAtTheCaret() {
        let (session, host) = self.makeSession(liveConversion: false)
        press("satouhanako←←←␣", on: session)
        #expect(host.markedText == "さとう はなこ")
        press("⏎", on: session)
        #expect(host.inserted == ["さとう はなこ"])
    }

    @Test("大文字で始めた英字の入力（型番）: 空白を挟んでも打ったまま")
    func modelNumberStaysAsTyped() {
        for live in [false, true] {
            let (session, host) = self.makeSession(liveConversion: live)
            press("ABC␣123", on: session)
            #expect(host.markedText == "ABC 123", "live \(live)")
            press("⏎", on: session)
            #expect(host.inserted == ["ABC 123"], "live \(live)")
        }
    }

    @Test("候補を選んでいる間の Shift+Space は前の候補で、空白は入らない")
    func onTheCandidatesItIsTheCandidateBefore() {
        let (session, host) = self.makeSession(liveConversion: true)
        press("satou変", on: session)
        #expect(session.inputState == .selecting)
        let first = host.markedText
        press("変", on: session)
        let second = host.markedText
        #expect(second != first)
        press("␣", on: session)
        #expect(host.markedText == first)
        #expect(session.inputState == .selecting)
        #expect(count(of: " ", in: host.markedText) == 0 && count(of: "　", in: host.markedText) == 0)
    }

    @Test("変換しても空白は打ったまま 1 つ残る: 表示、Enter、Space の後の Enter", arguments: ["satou␣hanako", "toukyou␣oosaka", "kyouha␣iitenkidesu"])
    func theSpaceStaysThroughConversion(keys: String) {
        let (live, liveHost) = self.makeSession(liveConversion: true)
        press(keys, on: live)
        #expect(count(of: " ", in: liveHost.markedText) == 1, "\(liveHost.markedText)")
        press("⏎", on: live)
        let committed = liveHost.inserted.joined()
        #expect(count(of: " ", in: committed) == 1 && count(of: "　", in: committed) == 0, "\(committed)")
        #expect(committed.split(separator: " ").count == 2, "\(committed)")

        let (converted, convertedHost) = self.makeSession(liveConversion: true)
        press(keys + "変", on: converted)
        #expect(converted.inputState == .selecting)
        #expect(count(of: " ", in: convertedHost.markedText) == 1, "\(convertedHost.markedText)")
        press("⏎", on: converted)
        let afterSpace = convertedHost.inserted.joined()
        #expect(count(of: " ", in: afterSpace) == 1 && count(of: "　", in: afterSpace) == 0, "\(afterSpace)")
    }

    @Test("英数キーで英字に切り替えて打った空白と同じ結果になる", arguments: ["satou␣hanako", "toukyou␣oosaka", "kyouha␣iitenkidesu"])
    func sameAsTheSpaceTypedInEnglish(keys: String) {
        let (session, host) = self.makeSession(liveConversion: true)
        press(keys + "⏎", on: session)
        // The same keys, the space typed by 英数, Space, かな
        let (other, otherHost) = self.makeSession(liveConversion: true)
        press(keys.replacingOccurrences(of: "␣", with: "英変か") + "⏎", on: other)
        #expect(host.inserted.joined() == otherHost.inserted.joined())
    }

    @Test("F6〜F10 は空白を含む読みにも働き、空白は残る")
    func functionKeysKeepTheSpace() {
        let forms: [(key: String, shown: String)] = [("⑥", "さとう はなこ"), ("⑦", "サトウ ハナコ"), ("⑧", "ｻﾄｳ ﾊﾅｺ"), ("⑩", "satou hanako")]
        for form in forms {
            let (session, host) = self.makeSession(liveConversion: true)
            press("satou␣hanako" + form.key, on: session)
            #expect(host.markedText == form.shown, "\(form.key)")
            press("⏎", on: session)
            #expect(host.inserted.joined() == form.shown, "\(form.key)")
        }
        // F9 (full-width letters): the space is there once, in one of the two widths
        let (session, host) = self.makeSession(liveConversion: true)
        press("satou␣hanako⑨", on: session)
        #expect(count(of: " ", in: host.markedText) + count(of: "　", in: host.markedText) == 1, "\(host.markedText)")
    }

    @Test("文節を伸び縮みさせても、空白を含む入力は 1 字も失われない")
    func resizingClausesLosesNothing() {
        let (session, host) = self.makeSession(liveConversion: true)
        press("satou␣hanako変", on: session)
        let reading = session.segmentsManager.convertTarget
        #expect(reading == "さとう はなこ")
        for key in "◀◀▶▶▶◀" {
            press(String(key), on: session)
            #expect(session.segmentsManager.convertTarget == reading, "\(key): \(session.segmentsManager.convertTarget)")
            #expect(count(of: " ", in: host.markedText) == 1, "\(key): \(host.markedText)")
        }
        press("⏎", on: session)
        #expect(count(of: " ", in: host.inserted.joined()) == 1, "\(host.inserted)")
    }

    @Test("打っている途中の Shift+Space は、キーの働きがどちらの幅を持っていても半角の空白")
    func halfWidthWhateverTheSetting() {
        let (session, host) = self.makeSession(liveConversion: true)
        press("satou", on: session)
        // The action with the full width, which Shift+Space carried when Space was set to half-width (it carries the
        // half width always now, see `spaceKeysAreOneForEachWidth`)
        let answer = session.inputState.event(
            eventCore: spaceKey([.shift]),
            userAction: .space(prefersFullWidthWhenInput: true),
            inputLanguage: .japanese,
            liveConversionEnabled: true,
            keyBindingStyle: .msIME
        )
        guard case .appendPieceToMarkedText(let pieces) = answer.0 else {
            Issue.record("Shift+Space did not type: \(answer.0)")
            return
        }
        session.segmentsManager.insertAtCursorPosition(pieces: pieces, inputStyle: .mapped(id: .defaultRomanToKana))
        press("hanako", on: session)
        #expect(count(of: " ", in: host.markedText) == 1 && count(of: "　", in: host.markedText) == 0, "\(host.markedText)")
        press("⏎", on: session)
        let committed = host.inserted.joined()
        #expect(count(of: " ", in: committed) == 1 && count(of: "　", in: committed) == 0, "\(committed)")
    }

    @Test("空白を含めて確定した後、空白なしで同じ読みを打っても空白は出てこない（学習に空白が残らない）")
    func learningDoesNotBringTheSpaceBack() {
        let (session, host) = self.makeSession(liveConversion: true)
        for _ in 0 ..< 3 {
            press("satou␣hanako変⏎", on: session)
        }
        host.inserted = []
        press("satouhanako⏎", on: session)
        #expect(count(of: " ", in: host.inserted.joined()) == 0, "\(host.inserted)")
        host.inserted = []
        press("satouhanako変⏎", on: session)
        #expect(count(of: " ", in: host.inserted.joined()) == 0, "\(host.inserted)")
    }
}

// MARK: - As the app converts (Zenzai, the identification model, the reading judge)
#if canImport(ContinuationMLX)

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let scriptModel = repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true)
private let models = EvaluationModels(repository: repository, environment: [:])
private let readingJudge = try? CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))
private let hasModels = models.hasZenzai && readingJudge != nil

/// What the keys of `script`, a pause and Enter commit, and what was shown before Enter: live conversion with Zenzai,
/// the bundled identification model and the bundled reading judge, as the app
@MainActor
private func typedAsTheApp(_ script: String) -> (shown: String, committed: String) {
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
    let host = InputSessionTests.RecordingHost()
    session.host = host
    press(script, on: session)
    pauses.pause()
    let shown = host.markedText
    press("⏎", on: session)
    return (shown, host.inserted.joined())
}

/// Inputs with spaces typed by Shift+Space, and what each side of the space is to be: model numbers, phone numbers,
/// names, words in letters, in sentences and alone
private let spacedInputs: [(keys: String, committed: String?)] = [
    ("ABC␣123", "ABC 123"),
    ("katabanhaABC␣123desu.", "型番はABC 123です。"),
    ("090␣1234␣5678", "090 1234 5678"),
    ("denwabangouha090␣1234␣5678desu.", "電話番号は090 1234 5678です。"),
    ("Windows␣11wotukau.", "Windows 11を使う。"),
    ("satou␣hanako", nil),
    ("watashiha␣satou␣hanakodesu.", nil),
    ("toukyou␣oosaka␣nagoya", nil),
    ("kyouha␣iitenkidesu.", nil),
    // The full-width space of Ctrl+Shift+Space
    ("satou□hanako", nil),
    ("watashiha□satou□hanakodesu.", nil),
    ("toukyou□oosaka□nagoya", nil),
    ("ABC□123", "ABC　123"),
    // The space of Option+Space, of the setting's width
    ("satou◇hanako", nil),
    ("katabanhaABC◇123desu.", nil),
    ("toukyou◇oosaka◇nagoya", nil)
]

@MainActor
@Test("アプリと同じ変換（Zenzai・見分け・読みの判定）で、Shift+Space の空白は打った数だけ半角で、Ctrl+Shift+Space の空白は全角で、Option+Space の空白は設定の幅で残り、型番や電話番号は打ったまま", .enabled(if: hasModels), arguments: spacedInputs.indices)
func spacesStayAsTheAppConverts(row: Int) {
    let input = spacedInputs[row]
    let result = typedAsTheApp(input.keys)
    // Ctrl+Shift+Space (full-width) or Option+Space (the setting's width): typed as many times, of that width only
    let full = count(of: "□", in: input.keys) + count(of: "◇", in: input.keys)
    guard full == 0 else {
        let (space, other): (Character, Character) = input.keys.contains("◇") && settingSpace == " " ? (" ", "　") : ("　", " ")
        #expect(count(of: space, in: result.shown) == full && count(of: other, in: result.shown) == 0, "shown \(result.shown)")
        #expect(count(of: space, in: result.committed) == full && count(of: other, in: result.committed) == 0, "committed \(result.committed)")
        #expect(result.committed.split(separator: space, omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty }, "committed \(result.committed)")
        if let committed = input.committed {
            #expect(result.committed == committed)
        }
        return
    }
    let typed = count(of: "␣", in: input.keys)
    // The same keys with the space typed in English (英数, Space, かな). One
    // space only: two 英数 keys as fast as a test presses them are a double tap, which commits the input in letters
    let before = typed == 1 ? typedAsTheApp(input.keys.replacingOccurrences(of: "␣", with: "英変か")).committed : "-"
    #expect(count(of: " ", in: result.shown) == typed, "shown \(result.shown)")
    #expect(count(of: " ", in: result.committed) == typed && count(of: "　", in: result.committed) == 0, "committed \(result.committed)")
    #expect(result.committed.split(separator: " ", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty }, "committed \(result.committed)")
    if let committed = input.committed {
        #expect(result.committed == committed)
    }
}
#endif
