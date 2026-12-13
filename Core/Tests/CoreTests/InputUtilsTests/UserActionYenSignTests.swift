import Core
import Foundation
import KanaKanjiConverterModule
import Testing

/// What the key makes (intentions preferred: ￥ for the yen piece of the Japanese mode), every setting given
private func typed(
    _ key: String,
    modifiers: KeyEventCore.ModifierFlag = [],
    language: InputLanguage,
    typeBackSlash: Bool,
    halfWidthSymbols: Bool = false,
    yenSignInJapaneseOnly: Bool
) -> String? {
    let action = UserAction.getUserAction(
        eventCore: KeyEventCore(modifierFlags: modifiers, characters: key, charactersIgnoringModifiers: key, keyCode: 0),
        inputLanguage: language,
        typeBackSlash: typeBackSlash,
        typeHalfWidthSymbols: halfWidthSymbols,
        yenSignInJapaneseOnly: yenSignInJapaneseOnly
    )
    guard case .input(let pieces) = action else {
        return nil
    }
    return pieces.inputString(preferIntention: true)
}

/// Config.YenSignInJapaneseOnly off: what the keys made before it, for ¥ and \ in both languages and both values of
/// typeBackSlash (full-width symbols):
///
/// | key | language | typeBackSlash false | typeBackSlash true |
/// |-----|----------|---------------------|--------------------|
/// | ¥   | japanese | ￥                  | ＼                 |
/// | \   | japanese | ￥                  | ＼                 |
/// | ¥   | english  | ¥                   | \                  |
/// | \   | english  | ¥                   | \                  |
@Test func testYenSignInJapaneseOnlyOffKeepsTheKeysAsBefore() {
    for key in ["¥", "\\"] {
        #expect(typed(key, language: .japanese, typeBackSlash: false, yenSignInJapaneseOnly: false) == "￥", "\(key)")
        #expect(typed(key, language: .japanese, typeBackSlash: true, yenSignInJapaneseOnly: false) == "＼", "\(key)")
        #expect(typed(key, language: .english, typeBackSlash: false, yenSignInJapaneseOnly: false) == "¥", "\(key)")
        #expect(typed(key, language: .english, typeBackSlash: true, yenSignInJapaneseOnly: false) == "\\", "\(key)")
        // Half-width symbols, as before: the yen sign or the backslash as typed
        #expect(typed(key, language: .japanese, typeBackSlash: false, halfWidthSymbols: true, yenSignInJapaneseOnly: false) == "¥", "\(key)")
        #expect(typed(key, language: .japanese, typeBackSlash: true, halfWidthSymbols: true, yenSignInJapaneseOnly: false) == "\\", "\(key)")
    }
}

/// Config.YenSignInJapaneseOnly on (Windows): ￥ in Japanese with full-width symbols, the backslash in Latin letters and
/// with half-width symbols, as Microsoft IME types the key
@Test func testYenSignInJapaneseOnlyFollowsWindowsConvention() {
    for key in ["¥", "\\"] {
        #expect(typed(key, language: .japanese, typeBackSlash: false, yenSignInJapaneseOnly: true) == "￥", "\(key)")
        #expect(typed(key, language: .english, typeBackSlash: false, yenSignInJapaneseOnly: true) == "\\", "\(key)")
        #expect(typed(key, language: .japanese, typeBackSlash: false, halfWidthSymbols: true, yenSignInJapaneseOnly: true) == "\\", "\(key)")
    }
}

/// The user's choice of the backslash still wins with Config.YenSignInJapaneseOnly on: a backslash everywhere
@Test func testTypeBackSlashWinsOverYenSignInJapaneseOnly() {
    for key in ["¥", "\\"] {
        #expect(typed(key, language: .japanese, typeBackSlash: true, yenSignInJapaneseOnly: true) == "＼", "\(key)")
        #expect(typed(key, language: .japanese, typeBackSlash: true, halfWidthSymbols: true, yenSignInJapaneseOnly: true) == "\\", "\(key)")
        #expect(typed(key, language: .english, typeBackSlash: true, yenSignInJapaneseOnly: true) == "\\", "\(key)")
    }
}

/// Shift with the key is the vertical bar, whatever the settings
@Test func testShiftYenKeyIsTheVerticalBarWithYenSignInJapaneseOnly() {
    for key in ["¥", "\\"] {
        for flag in [false, true] {
            #expect(typed(key, modifiers: [.shift], language: .japanese, typeBackSlash: false, yenSignInJapaneseOnly: flag) == "｜", "\(key) \(flag)")
            #expect(typed(key, modifiers: [.shift], language: .english, typeBackSlash: false, yenSignInJapaneseOnly: flag) == "|", "\(key) \(flag)")
        }
    }
}
