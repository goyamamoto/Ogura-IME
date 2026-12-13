import Core
@testable import OguraEngine
import Testing

private func event(_ symbol: UInt32, _ modifiers: UInt32 = 0) -> KeyEventCore? {
    guard case .key(let event) = KeyTranslation.meaning(of: LinuxKey(symbol: symbol, modifiers: modifiers)) else {
        return nil
    }
    return event
}

@Suite("キーの翻訳")
struct KeyTranslationTests {
    @Test("文字はそのまま、Shift と Ctrl は修飾として渡す")
    func characters() {
        #expect(event(0x61)?.characters == "a")
        #expect(event(0x61)?.modifierFlags == [])
        #expect(event(0x41, 1)?.characters == "A")
        #expect(event(0x41, 1)?.modifierFlags == [.shift])
        #expect(event(0x75, 4)?.charactersIgnoringModifiers == "u")
        #expect(event(0x75, 4)?.modifierFlags == [.control])
        #expect(event(0xA5)?.characters == "¥")
        #expect(event(0x0100_3042)?.characters == "あ")
    }

    @Test("文字の無いキーは Core のキー番号になる", arguments: [
        (0xFF0D, 0x24), (0xFF8D, 0x4C), (0xFF09, 48), (0xFE20, 48), (0x20, 49), (0xFF08, 51), (0xFFFF, 0x75), (0xFF1B, 53),
        (0xFF51, 123), (0xFF53, 124), (0xFF54, 125), (0xFF52, 126), (0xFFC3, 97), (0xFFC4, 98), (0xFFC5, 100), (0xFFC6, 101),
        (0xFFC7, 109), (0xFF30, 102), (0xFF27, 104), (0xFF31, 104), (0xFF34, 102)
    ] as [(UInt32, UInt16)])
    func namedKeys(symbol: UInt32, keyCode: UInt16) {
        #expect(event(symbol)?.keyCode == keyCode)
    }

    @Test("数字の段は候補を選ぶキー、Shift を押した数字の段とテンキーは文字")
    func digits() {
        #expect(event(0x31)?.keyCode == 18)
        #expect(event(0x30)?.keyCode == 29)
        #expect(event(0x21, 1)?.keyCode == 0)
        #expect(event(0x21, 1)?.characters == "!")
        #expect(event(0xFFB1)?.characters == "1")
        #expect(event(0xFFB1)?.keyCode == 0)
    }

    @Test("Alt と Super の付いたキー、修飾キーだけのときは入力のものではない")
    func notForInput() {
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0x66, modifiers: LinuxKey.Modifier.alt)) == .notForInput)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0x66, modifiers: LinuxKey.Modifier.super)) == .notForInput)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFFE1)) == .notForInput)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFFE3)) == .notForInput)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF23)) == .henkan)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF22)) == .muhenkan)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF2A)) == .modeToggle)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF28)) == .modeToggle)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF29)) == .modeToggle)
    }

    @Test("変換・無変換で入力を切り替えるときは、かなと英数のキーそのもの。既定と convert は今までどおり")
    func henkanKeys() {
        for modifiers: UInt32 in [0, LinuxKey.Modifier.shift, LinuxKey.Modifier.control, LinuxKey.Modifier.alt] {
            #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF23, modifiers: modifiers), henkanKeys: .switchMode)
                == KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF31, modifiers: modifiers)))
            #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF22, modifiers: modifiers), henkanKeys: .switchMode)
                == KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF34, modifiers: modifiers)))
        }
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF23), henkanKeys: .convert) == .henkan)
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF22), henkanKeys: .convert) == .muhenkan)
        // Other keys are the same either way
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0x61), henkanKeys: .switchMode) == KeyTranslation.meaning(of: LinuxKey(symbol: 0x61)))
        #expect(KeyTranslation.meaning(of: LinuxKey(symbol: 0xFF2A), henkanKeys: .switchMode) == .modeToggle)
    }
}
