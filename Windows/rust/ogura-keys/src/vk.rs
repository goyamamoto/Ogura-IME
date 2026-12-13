//! Virtual-key codes.
//!
//! Values from Microsoft's "Virtual-Key Codes" page (learn.microsoft.com/windows/win32/inputdev/virtual-key-codes).
//! The codes 0xF0–0xF5 are listed there only as "OEM specific"; their names here are the Windows SDK's (`winuser.h`
//! `VK_OEM_*`, the same values as `ime.h`'s `VK_DBE_*`), and which Japanese key sends which is not stated by that page.

pub const BACK: u16 = 0x08;
pub const TAB: u16 = 0x09;
pub const RETURN: u16 = 0x0D;
pub const SHIFT: u16 = 0x10;
pub const CONTROL: u16 = 0x11;
/// Alt
pub const MENU: u16 = 0x12;
pub const PAUSE: u16 = 0x13;
pub const CAPITAL: u16 = 0x14;
/// "IME Kana mode"
pub const KANA: u16 = 0x15;
/// "IME On"
pub const IME_ON: u16 = 0x16;
/// "IME Kanji mode"
pub const KANJI: u16 = 0x19;
/// "IME Off"
pub const IME_OFF: u16 = 0x1A;
pub const ESCAPE: u16 = 0x1B;
/// "IME convert": 変換
pub const CONVERT: u16 = 0x1C;
/// "IME nonconvert": 無変換
pub const NONCONVERT: u16 = 0x1D;
pub const SPACE: u16 = 0x20;
/// Page Up
pub const PRIOR: u16 = 0x21;
/// Page Down
pub const NEXT: u16 = 0x22;
pub const END: u16 = 0x23;
pub const HOME: u16 = 0x24;
pub const LEFT: u16 = 0x25;
pub const UP: u16 = 0x26;
pub const RIGHT: u16 = 0x27;
pub const DOWN: u16 = 0x28;
/// Print Screen
pub const SNAPSHOT: u16 = 0x2C;
pub const INSERT: u16 = 0x2D;
pub const DELETE: u16 = 0x2E;
pub const LWIN: u16 = 0x5B;
pub const RWIN: u16 = 0x5C;
/// The application (context menu) key
pub const APPS: u16 = 0x5D;
pub const NUMPAD0: u16 = 0x60;
pub const NUMPAD9: u16 = 0x69;
pub const MULTIPLY: u16 = 0x6A;
pub const ADD: u16 = 0x6B;
pub const SEPARATOR: u16 = 0x6C;
pub const SUBTRACT: u16 = 0x6D;
pub const DECIMAL: u16 = 0x6E;
pub const DIVIDE: u16 = 0x6F;
pub const F1: u16 = 0x70;
pub const F6: u16 = 0x75;
pub const F7: u16 = 0x76;
pub const F8: u16 = 0x77;
pub const F9: u16 = 0x78;
pub const F10: u16 = 0x79;
pub const F12: u16 = 0x7B;
pub const NUMLOCK: u16 = 0x90;
pub const SCROLL: u16 = 0x91;
pub const LSHIFT: u16 = 0xA0;
pub const RSHIFT: u16 = 0xA1;
pub const LCONTROL: u16 = 0xA2;
pub const RCONTROL: u16 = 0xA3;
pub const LMENU: u16 = 0xA4;
pub const RMENU: u16 = 0xA5;
/// US ;: — Japanese :*
pub const OEM_1: u16 = 0xBA;
/// US =+ — Japanese ;+
pub const OEM_PLUS: u16 = 0xBB;
pub const OEM_COMMA: u16 = 0xBC;
/// US -_ — Japanese -=
pub const OEM_MINUS: u16 = 0xBD;
pub const OEM_PERIOD: u16 = 0xBE;
pub const OEM_2: u16 = 0xBF;
/// US `~ — Japanese @`
pub const OEM_3: u16 = 0xC0;
pub const OEM_4: u16 = 0xDB;
/// US \| — Japanese ¥|
pub const OEM_5: u16 = 0xDC;
pub const OEM_6: u16 = 0xDD;
/// US '" — Japanese ^~
pub const OEM_7: u16 = 0xDE;
/// The key between the left Shift and Z on 102-key keyboards — Japanese ろ (\_)
pub const OEM_102: u16 = 0xE2;
/// An input method is working on the key
pub const PROCESSKEY: u16 = 0xE5;
/// A Unicode character put in by a program
pub const PACKET: u16 = 0xE7;
/// `VK_DBE_ALPHANUMERIC`: 英数
pub const OEM_ATTN: u16 = 0xF0;
/// `VK_DBE_KATAKANA`
pub const OEM_FINISH: u16 = 0xF1;
/// `VK_DBE_HIRAGANA`: カタカナ/ひらがな
pub const OEM_COPY: u16 = 0xF2;
/// `VK_DBE_SBCSCHAR`: 半角/全角 (one of its two codes)
pub const OEM_AUTO: u16 = 0xF3;
/// `VK_DBE_DBCSCHAR`: 半角/全角 (the other)
pub const OEM_ENLW: u16 = 0xF4;

/// A modifier, or a lock, on its own
pub fn is_modifier(code: u16) -> bool {
    matches!(
        code,
        SHIFT | CONTROL | MENU | CAPITAL | LWIN | RWIN | NUMLOCK | SCROLL | LSHIFT | RSHIFT | LCONTROL | RCONTROL | LMENU | RMENU
    )
}
