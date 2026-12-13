import Core

/// A key as the Linux input method framework gives it: an X11 key symbol (the layout and Shift already applied) and the
/// modifiers held
public struct LinuxKey: Codable, Sendable, Equatable {
    public var symbol: UInt32
    public var modifiers: UInt32
    public var isRepeat: Bool
    /// When it was pressed, in seconds since the system started. Nil when not known
    public var time: Double?

    public init(symbol: UInt32, modifiers: UInt32 = 0, isRepeat: Bool = false, time: Double? = nil) {
        self.symbol = symbol
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.time = time
    }

    /// X11's modifier bits
    public enum Modifier {
        public static let shift: UInt32 = 1 << 0
        public static let capsLock: UInt32 = 1 << 1
        public static let control: UInt32 = 1 << 2
        /// Mod1
        public static let alt: UInt32 = 1 << 3
        /// Mod4
        public static let `super`: UInt32 = 1 << 6
    }
}

/// What a key means to the input session: keys of Core (numbered as on the Mac), or keys only Linux keyboards have
public enum KeyMeaning: Equatable {
    case key(KeyEventCore)
    /// 変換
    case henkan
    /// 無変換
    case muhenkan
    /// 半角/全角: from hiragana to Latin letters and back
    case modeToggle
    /// A modifier on its own, or a key no input method takes: not for the input
    case notForInput
}

public enum KeyTranslation {
    /// What `key` means, with 変換 and 無変換 as `henkanKeys` sets them: with `switchMode` they are the かな and 英数 keys
    /// themselves (Lang1, Lang2), whatever state the input is in
    public static func meaning(of key: LinuxKey, henkanKeys: Settings.HenkanKeys = .convert) -> KeyMeaning {
        if henkanKeys == .switchMode, let alias = Self.modeSwitchingAlias[key.symbol] {
            var aliased = key
            aliased.symbol = alias
            return Self.meaning(of: aliased)
        }
        if key.modifiers & (LinuxKey.Modifier.alt | LinuxKey.Modifier.super) != 0 {
            // Menus and the desktop's own keys (on the Mac, Option makes characters; on Linux Alt opens menus)
            return .notForInput
        }
        switch key.symbol {
        case 0xFF23: return .henkan
        case 0xFF22: return .muhenkan
        case 0xFF2A, 0xFF28, 0xFF29: return .modeToggle // Zenkaku_Hankaku, Zenkaku, Hankaku
        default: break
        }
        var flags: KeyEventCore.ModifierFlag = []
        if key.modifiers & LinuxKey.Modifier.shift != 0 {
            flags.insert(.shift)
        }
        if key.modifiers & LinuxKey.Modifier.control != 0 {
            flags.insert(.control)
        }
        if let named = Self.named[key.symbol] {
            return .key(Self.event(characters: named.characters, keyCode: named.keyCode, flags: flags, key: key))
        }
        guard let character = Self.character(of: key.symbol) else {
            return .notForInput
        }
        // The number row (not the keypad): Core picks candidates with it, by the Mac's key numbers
        let keyCode = (0x30 ... 0x39).contains(key.symbol) ? Self.digits[character] ?? Self.letterKeyCode : Self.letterKeyCode
        return .key(Self.event(characters: String(character), keyCode: keyCode, flags: flags, key: key))
    }

    private static func event(characters: String, keyCode: UInt16, flags: KeyEventCore.ModifierFlag, key: LinuxKey) -> KeyEventCore {
        KeyEventCore(
            modifierFlags: flags,
            characters: characters,
            charactersIgnoringModifiers: characters,
            keyCode: keyCode,
            timestamp: key.time,
            isRepeat: key.isRepeat
        )
    }

    /// The character of a key symbol: Latin-1 as they are, Unicode ones by their code point, the keypad's
    static func character(of symbol: UInt32) -> Character? {
        switch symbol {
        case 0x20 ... 0x7E, 0xA0 ... 0xFF:
            return Unicode.Scalar(symbol).map(Character.init)
        case 0x0100_0100 ... 0x0110_FFFF:
            return Unicode.Scalar(symbol - 0x0100_0000).map(Character.init)
        case 0xFFB0 ... 0xFFB9: // The keypad's digits
            return Unicode.Scalar(symbol - 0xFFB0 + 0x30).map(Character.init)
        case 0xFFAA: return "*"
        case 0xFFAB: return "+"
        case 0xFFAD: return "-"
        case 0xFFBD: return "="
        default: return nil
        }
    }

    /// 変換 and 無変換 when they switch the mode: Hangul (Lang1, かな) and Hangul_Hanja (Lang2, 英数)
    private static let modeSwitchingAlias: [UInt32: UInt32] = [0xFF23: 0xFF31, 0xFF22: 0xFF34]

    /// Any key that Core takes by its character: the number of a key it gives no meaning of its own
    private static let letterKeyCode: UInt16 = 0

    private static let digits: [Character: UInt16] = [
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29
    ]

    /// The keys without a character, by key symbol: the Mac's key number and characters
    private static let named: [UInt32: (keyCode: UInt16, characters: String)] = [
        0x20: (49, " "), 0xFF80: (49, " "), // Space, the keypad's
        0xFF0D: (0x24, "\r"), 0xFF8D: (0x4C, "\r"), // Return, the keypad's Enter
        0xFF09: (48, "\t"), 0xFE20: (48, "\t"), 0xFF89: (48, "\t"), // Tab, Shift+Tab (ISO_Left_Tab), the keypad's
        0xFF08: (51, "\u{7F}"), // BackSpace
        0xFFFF: (0x75, "\u{F728}"), 0xFF9F: (0x75, "\u{F728}"), // Delete, the keypad's
        0xFF1B: (53, "\u{1B}"), // Escape
        0xFF51: (123, "\u{F702}"), 0xFF96: (123, "\u{F702}"), // Left
        0xFF53: (124, "\u{F703}"), 0xFF98: (124, "\u{F703}"), // Right
        0xFF54: (125, "\u{F701}"), 0xFF99: (125, "\u{F701}"), // Down
        0xFF52: (126, "\u{F700}"), 0xFF97: (126, "\u{F700}"), // Up
        0xFF50: (0x73, "\u{F729}"), 0xFF95: (0x73, "\u{F729}"), // Home
        0xFF57: (0x77, "\u{F72B}"), 0xFF9C: (0x77, "\u{F72B}"), // End
        0xFF55: (0x74, "\u{F72C}"), 0xFF9A: (0x74, "\u{F72C}"), // Page Up
        0xFF56: (0x79, "\u{F72D}"), 0xFF9B: (0x79, "\u{F72D}"), // Page Down
        0xFFC3: (97, "\u{F709}"), 0xFFC4: (98, "\u{F70A}"), 0xFFC5: (100, "\u{F70B}"), // F6, F7, F8
        0xFFC6: (101, "\u{F70C}"), 0xFFC7: (109, "\u{F70D}"), // F9, F10
        0xFF30: (102, ""), // 英数 (Eisu_toggle)
        0xFF25: (104, ""), 0xFF26: (104, ""), 0xFF27: (104, ""), // ひらがな, カタカナ, カタカナ/ひらがな
        // かな and 英数 of a keyboard that has them as Lang1 and Lang2 (a Mac's, and others'): Linux names the two keys
        // after the Korean ones whatever the layout (Hangul, Hangul_Hanja), and input methods read them as on and off
        0xFF31: (104, ""), 0xFF34: (102, ""),
        0xFFAF: (0x4B, "/"), 0xFFAC: (0x5F, ","), 0xFFAE: (0x41, ".") // The keypad's / , .
    ]
}
