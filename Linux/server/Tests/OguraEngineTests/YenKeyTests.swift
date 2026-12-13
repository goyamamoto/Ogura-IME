import Core
@testable import OguraEngine
import Testing

/// What the key with the symbol makes in the mode, with the server's defaults (`Settings.applyLinuxDefaults`) and the
/// settings Config holds
private func typed(_ symbol: UInt32, _ language: InputLanguage) -> String? {
    guard case .key(let event) = KeyTranslation.meaning(of: LinuxKey(symbol: symbol)),
          case .input(let pieces) = UserAction.getUserAction(eventCore: event, inputLanguage: language) else {
        return nil
    }
    return pieces.inputString(preferIntention: true)
}

@Suite("円記号とバックスラッシュのキー")
struct YenKeyTests {
    #if os(Windows)
    @Test("Windows の既定では、U+005C のキーは日本語で ￥（U+FFE5）、英字で \\（U+005C）。Microsoft IME と同じ")
    func windowsDefaults() {
        Settings.applyLinuxDefaults()
        #expect(Config.YenSignInJapaneseOnly().value)
        #expect(!Config.TypeBackSlash().value)
        #expect(typed(0x5C, .japanese) == "\u{FFE5}")
        #expect(typed(0x5C, .english) == "\u{5C}")
    }
    #else
    @Test("Linux の既定は今までどおり: U+005C のキーは日本語で ＼（U+FF3C）、英字で \\（U+005C）")
    func linuxDefaults() {
        Settings.applyLinuxDefaults()
        #expect(Config.TypeBackSlash().value)
        #expect(!Config.YenSignInJapaneseOnly().value)
        #expect(typed(0x5C, .japanese) == "\u{FF3C}")
        #expect(typed(0x5C, .english) == "\u{5C}")
    }
    #endif
}
