import Foundation
import KanaKanjiConverterModule

public enum UserAction {
    case input([InputPiece])
    case backspace
    /// Forward delete with fn+Delete or the Del key
    case deleteForward
    case enter
    case space(prefersFullWidthWhenInput: Bool)
    case escape
    case tab
    case unknown
    case かな
    case 英数
    case navigation(NavigationDirection)
    case function(Function)
    case number(Number)
    case editSegment(Int)
    case forget
    case deadKey(String)
    case startUnicodeInput
    /// Continue writing (Shift+Tab, Ctrl+/, F19)
    case continuation

    public enum NavigationDirection: Sendable, Equatable, Hashable {
        case up, down, right, left
    }

    public enum Function: Sendable, Equatable, Hashable {
        case six, seven, eight, nine, ten
    }

    public enum Number: Sendable, Equatable, Hashable {
        case one, two, three, four, five, six, seven, eight, nine, zero, shiftZero
        public var intValue: Int {
            switch self {
            case .one: 1
            case .two: 2
            case .three: 3
            case .four: 4
            case .five: 5
            case .six: 6
            case .seven: 7
            case .eight: 8
            case .nine: 9
            case .zero: 0
            case .shiftZero: 0
            }
        }

        public var inputPiece: InputPiece {
            switch self {
            case .one: .character("1")
            case .two: .character("2")
            case .three: .character("3")
            case .four: .character("4")
            case .five: .character("5")
            case .six: .character("6")
            case .seven: .character("7")
            case .eight: .character("8")
            case .nine: .character("9")
            case .zero: .character("0")
            case .shiftZero: .key(intention: "0", input: "0", modifiers: [.shift])
            }
        }

        public var inputString: String {
            switch self {
            case .one: "1"
            case .two: "2"
            case .three: "3"
            case .four: "4"
            case .five: "5"
            case .six: "6"
            case .seven: "7"
            case .eight: "8"
            case .nine: "9"
            case .zero: "0"
            case .shiftZero: "0"
            }
        }
    }

    /// The keys typed in half width when Config.TypeHalfWidthSymbols is on: the symbol keys the Japanese mode makes full
    /// width, except the punctuation keys (Config.PunctuationStyle), the long vowel mark (ー), the middle dot (・), and the
    /// brackets 「」『』, which are Japanese writing
    static let halfWidthSymbolKeys: Set<Character> = [
        "!", "\"", "#", "$", "%", "&", "'", "(", ")", "=", "~", "|", "`", "+", "*", "<", ">", "?", "_", "^", "\\", "¥", "@", ";", ":"
    ]

    /// The character the key `c` is meant to make in the Japanese mode (％ for %); nil when it is the key itself
    private static func intention(_ c: Character, invertPunctuation: Bool, typeHalfWidthSymbols: Bool) -> Character? {
        switch c {
        case ",":
            let normal: Character = switch Config.PunctuationStyle().value {
            case .kutenAndComma, .periodAndComma: "，"
            default: KeyMap.h2zMap(c) ?? "、"
            }
            if invertPunctuation {
                return normal == "，" ? "、" : "，"
            }
            return normal
        case ".":
            let normal: Character = switch Config.PunctuationStyle().value {
            case .periodAndToten, .periodAndComma: "．"
            default: KeyMap.h2zMap(c) ?? "。"
            }
            if invertPunctuation {
                return normal == "．" ? "。" : "．"
            }
            return normal
        default:
            if typeHalfWidthSymbols, Self.halfWidthSymbolKeys.contains(c) {
                return nil
            }
            return KeyMap.h2zMap(c)
        }
    }

    /// Key code reserved for "continue writing" (F19). You can make a key on your keyboard send this code.
    public static let continuationKeyCode: UInt16 = 80
    /// What the keys that type a space type (Ctrl+Shift+Space the full-width one, Option+Space the one of Space's
    /// setting): the space as a character typed
    public static func typedSpace(fullWidth: Bool) -> [InputPiece] {
        [.character(fullWidth ? "　" : " ")]
    }
    /// The space `pieces` are, when they are what a key that types a space types (see `typedSpace`)
    public static func typedSpace(in pieces: [InputPiece]) -> String? {
        guard pieces.count == 1, case .character(let character) = pieces[0], character == " " || character == "　" else {
            return nil
        }
        return String(character)
    }

    // This kind of code can only get complex, so disable the lint
    // swiftlint:disable:next cyclomatic_complexity
    public static func getUserAction(
        eventCore: KeyEventCore,
        inputLanguage: InputLanguage,
        typeBackSlash: Bool? = nil,
        typeHalfWidthSymbols: Bool? = nil,
        yenSignInJapaneseOnly: Bool? = nil,
        keyBindingStyle: Config.KeyBindingStyle.Value? = nil,
        continuationKeys: ContinuationKeys? = nil
    ) -> UserAction {
        let typeBackSlash = typeBackSlash ?? Config.TypeBackSlash().value
        let typeHalfWidthSymbols = typeHalfWidthSymbols ?? Config.TypeHalfWidthSymbols().value
        let yenSignInJapaneseOnly = yenSignInJapaneseOnly ?? Config.YenSignInJapaneseOnly().value
        let keyBindingStyle = keyBindingStyle ?? Config.KeyBindingStyle().value
        let continuationKeys = continuationKeys ?? ContinuationKeys.current
        if continuationKeys.contains(.shiftTab), eventCore.modifierFlags == [.shift], eventCore.keyCode == 48 {
            // Shift+Tab: continue writing (not passed to the app while Ogura is selected)
            return .continuation
        }
        if continuationKeys.contains(.f19), eventCore.modifierFlags.isEmpty, eventCore.keyCode == Self.continuationKeyCode {
            // F19: normal keyboards do not have it and macOS gives it no default function, so any key can be assigned to it on the keyboard side
            return .continuation
        }
        if continuationKeys.contains(.controlSlash), eventCore.modifierFlags == [.control], eventCore.charactersIgnoringModifiers == "/" {
            // Ctrl+/ : continue writing (neither MS-IME nor the macOS standard uses this key. Ctrl+; is half-width katakana)
            return .continuation
        }
        // see: https://developer.mozilla.org/ja/docs/Web/API/UI_Events/Keyboard_event_code_values#mac_%E3%81%A7%E3%81%AE%E3%82%B3%E3%83%BC%E3%83%89%E5%80%A4
        func keyMap(_ string: String, invertPunctuation: Bool = false) -> [InputPiece] {
            switch inputLanguage {
            case .english:
                return string.map { .character($0) }
            case .japanese:
                return string.map {
                    .key(intention: intention($0, invertPunctuation: invertPunctuation, typeHalfWidthSymbols: typeHalfWidthSymbols), input: $0, modifiers: [])
                }
            }
        }
        /// The symbols as typed, in half width, for keys that make a full-width symbol otherwise (［ with Option)
        func halfWidthKeys(_ string: String) -> [InputPiece] {
            string.map { .key(intention: nil, input: $0, modifiers: []) }
        }

        // Resolve action based on logical key character (ignoring modifiers)
        if let logicalKey = eventCore.charactersIgnoringModifiers?.lowercased() {
            if keyBindingStyle == .msIME, let action = Self.msIMEControlShortcut(logicalKey: logicalKey, modifierFlags: eventCore.modifierFlags) {
                return action
            }
            switch (logicalKey, eventCore.modifierFlags) {
            case (let key, [.option])
                    where DiacriticAttacher.deadKeyList.contains(key) && inputLanguage == .english:
                return .deadKey(key)

            case ("h", [.control]): // Control + h
                return .backspace
            case ("p", [.control]): // Control + p
                return .navigation(.up)
            case ("m", [.control]): // Control + m
                return .enter
            case ("n", [.control]): // Control + n
                return .navigation(.down)
            case ("f", [.control]): // Control + f
                return .navigation(.right)
            case ("i", [.control]): // Control + i
                return .editSegment(-1)  // Shift segment cursor left
            case ("o", [.control]): // Control + o
                return .editSegment(1)  // Shift segment cursor right
            case ("l", [.control]): // Control + l
                return .function(.nine)
            case ("j", [.control]): // Control + j
                return .function(.six)
            case ("k", [.control]): // Control + k
                return .function(.seven)
            case (";", [.control]): // Control + ;
                return .function(.eight)
            case (":", [.control]): // Control + :
                return .function(.ten)
            case ("'", [.control]): // Control + '
                return .function(.ten)
            case ("u", [.control, .shift]): // Shift + Control + u
                return .startUnicodeInput

            case ("¥", [.shift, .option]), ("¥", [.shift]), ("\\", [.shift, .option]), ("\\", [.shift]):
                return .input(keyMap("|"))
            case ("¥", []), ("\\", []):
                // The user's choice of the backslash wins; otherwise Windows' convention (Config.YenSignInJapaneseOnly)
                // makes the backslash where Latin letters or half-width symbols are typed
                let backslash = typeBackSlash || (yenSignInJapaneseOnly && (inputLanguage == .english || typeHalfWidthSymbols))
                return if backslash {
                    .input(keyMap("\\"))
                } else {
                    .input(keyMap("¥"))
                }
            case ("¥", [.option]), ("\\", [.option]):
                return if typeBackSlash {
                    .input(keyMap("¥"))
                } else {
                    .input(keyMap("\\"))
                }

            case ("/", [.shift, .option]) where inputLanguage == .japanese:
                return .input(keyMap("…"))
            case ("/", [.shift]) where inputLanguage == .japanese:
                return .input(keyMap("?"))
            case ("/", [.option]) where inputLanguage == .japanese:
                return .input(typeHalfWidthSymbols ? halfWidthKeys("/") : keyMap("／"))
            case ("[", [.option]) where inputLanguage == .japanese:
                return .input(typeHalfWidthSymbols ? halfWidthKeys("[") : keyMap("［"))
            case ("[", [.shift, .option]) where inputLanguage == .japanese:
                return .input(typeHalfWidthSymbols ? halfWidthKeys("{") : keyMap("｛"))
            case ("]", [.option]) where inputLanguage == .japanese:
                return .input(typeHalfWidthSymbols ? halfWidthKeys("]") : keyMap("］"))
            case ("]", [.shift, .option]) where inputLanguage == .japanese:
                return .input(typeHalfWidthSymbols ? halfWidthKeys("}") : keyMap("｝"))
            case (",", [.option]) where inputLanguage == .japanese:
                return .input(keyMap(",", invertPunctuation: true))
            case (".", [.option]) where inputLanguage == .japanese:
                return .input(keyMap(".", invertPunctuation: true))
            default:
                break
            }
        }

        if eventCore.keyCode == 49, inputLanguage == .japanese {
            // The keys that type a space, where Space converts: a character typed, so it goes into a reading being typed
            // (the other states: see `InputState`). In English both keys stay the app's
            switch eventCore.modifierFlags {
            case [.control, .shift]:
                // Ctrl+Shift+Space: the full-width space whatever Space's width setting is (MS-IME's key for it, and
                // the macOS input method's with its Windows-like keys)
                return .input(Self.typedSpace(fullWidth: true))
            case [.option]:
                // Option+Space: the space Space types with nothing typed, of the setting's width (the macOS input
                // method's key for a space typed into a reading, full-width there)
                return .input(Self.typedSpace(fullWidth: !Config.TypeHalfSpace().value))
            default:
                break
            }
        }
        if eventCore.modifierFlags.contains(.control), eventCore.keyCode != 51 {
            // After handling the known Control shortcuts through logicalKey,
            // pass undefined Control combinations to the host app before handling the physical keys below
            // Only Ctrl+Delete (keyCode 51) is handled as .forget in the Delete branch below
            return .unknown
        }

        // Resolve action based on physical key code
        switch eventCore.keyCode {
        case 0x24, 0x4C: // Enter (0x24) and Numpad Enter (0x4C)
            return .enter
        case 48: // Tab
            return .tab
        case 49: // Space
            if eventCore.modifierFlags.contains(.shift) {
                // Shift+Space is a half-width space whatever the setting is (the full-width one is Ctrl+Shift+Space,
                // above): one key for each width, so that neither depends on the setting
                return .space(prefersFullWidthWhenInput: false)
            }
            // Space alone follows the setting: full-width (U+3000) unless it is set to half-width
            return .space(prefersFullWidthWhenInput: !Config.TypeHalfSpace().value)
        case 51: // Delete
            if eventCore.modifierFlags.contains(.control) {
                return .forget
            } else {
                return .backspace
            }
        case 53: // Escape
            return .escape
        case 97: // F6
            return .function(.six)
        case 98: // F7
            return .function(.seven)
        case 100: // F8
            return .function(.eight)
        case 101: // F9
            return .function(.nine)
        case 109: // F10
            return .function(.ten)
        case 102: // 英数 (Eisu) key
            return .英数
        case 104: // Lang1/kVK_JIS_Kana
            return .かな
        case 123: // Left
            return .navigation(.left)
        case 124: // Right
            return .navigation(.right)
        case 125: // Down
            return .navigation(.down)
        case 126: // Up
            return .navigation(.up)
        case 0x4B: // Numpad Slash
            return .input([.character("/")])
        case 0x5F: // Numpad Comma
            return .input([.character(",")])
        case 0x41: // Numpad Period
            return .input([.character(".")])
        case 0x75: // Forward Delete (fn+Delete / Del)
            return .deleteForward
        case 0x73, 0x77, 0x74, 0x79, 0x47:
            // On the numpad these keys mean: move the cursor to the start of the input, move it to the end, go back one page in the candidate list, go forward one page, and clear all input (a stronger Escape). These actions are not supported, so they are disabled explicitly
            return .unknown
        case 18, 19, 20, 21, 23, 22, 26, 28, 25, 29:
            // Control+number is used for app or OS shortcuts, so do not treat it as number input
            // It is already handled as .unknown before the keyCode switch, but handle it here too, just in case
            if eventCore.modifierFlags.isDisjoint(with: [.shift, .option, .control]) {
                let number: UserAction.Number = [
                    18: .one,
                    19: .two,
                    20: .three,
                    21: .four,
                    23: .five,
                    22: .six,
                    26: .seven,
                    28: .eight,
                    25: .nine,
                    29: .zero
                ][eventCore.keyCode]!
                return .number(number)
            } else if eventCore.keyCode == 29 && eventCore.modifierFlags.contains(.shift) && eventCore.characters == "0" {
                // On a JIS keyboard, Shift+0 needs special handling
                return .number(.shiftZero)
            } else {
                // go default
                fallthrough
            }
        default:
            if let text = eventCore.characters, isPrintable(text) {
                return .input(keyMap(text))
            } else {
                return .unknown
            }
        }
    }

    /// Ctrl shortcuts from MS-IME. These take priority over the macOS standard bindings.
    /// When there is no input, `InputState` passes all of them through to the app (so they do not block undo with Ctrl+Z and similar).
    private static func msIMEControlShortcut(logicalKey: String, modifierFlags: KeyEventCore.ModifierFlag) -> UserAction? {
        guard modifierFlags == [.control] else {
            return nil
        }
        let shortcuts: [String: UserAction] = [
            "u": .function(.six),          // Hiragana
            "i": .function(.seven),        // Full-width katakana
            "o": .function(.eight),        // Half-width katakana
            "p": .function(.nine),         // Full-width alphanumerics
            "t": .function(.ten),          // Half-width alphanumerics
            "k": .editSegment(-1),         // Shrink the segment
            "l": .editSegment(1),          // Extend the segment
            "e": .navigation(.up),         // Previous candidate
            "x": .navigation(.down),       // Next candidate
            "n": .navigation(.right),      // Move on to the next clause
            "d": .navigation(.right),      // Move on to the next clause
            "s": .navigation(.left),       // Move back to the previous clause
            "z": .escape,                  // Cancel conversion / clear all
            "g": .escape,
            "\r": .enter                   // Commit with Ctrl+Enter
        ]
        return shortcuts[logicalKey]
    }

    private static func isPrintable(_ text: String) -> Bool {
        let printable: CharacterSet = [.alphanumerics, .symbols, .punctuationCharacters]
            .reduce(into: CharacterSet()) {
                $0.formUnion($1)
            }
        return CharacterSet(text.unicodeScalars).isSubset(of: printable)
    }

}
