//! A Windows key press as the key the conversion server takes today.
//!
//! The server reads keys as the Linux front ends send them: an X11 key symbol with the layout and Shift already applied,
//! and X11's modifier bits (`Linux/server/Sources/OguraEngine/KeyTranslation.swift`). This crate makes that key from what
//! a text service sees on Windows: the virtual-key code, the modifiers held, and the character Windows would make of the
//! key (`ToUnicodeEx`), when the caller has it. It decides nothing about the input itself: which key does what is the
//! server's (and Core's) business, as on Linux.
//!
//! The virtual-key codes are those of Microsoft's "Virtual-Key Codes" page (`vk`). Where that page lists a code only as
//! "OEM specific" (0xE9–0xF5) the Japanese meaning used here is that of the `VK_DBE_*` names in the Windows SDK's
//! `ime.h`; what a Japanese keyboard really sends for those keys was measured (`Windows/docs/development.md`).

use ogura_protocol::{modifier, Key};

pub mod presses;
pub mod vk;

/// The layout the characters come from when the caller does not give the character
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layout {
    /// Japanese 106/109 (JIS)
    Japanese,
    /// US 101/104 (ANSI)
    Us,
}

/// A key pressed, as a text service sees it
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WindowsKey {
    /// The virtual-key code (the `wParam` of a key event)
    pub vk: u16,
    /// The extended-key flag (bit 24 of the `lParam`): the keypad's Enter is `VK_RETURN` with it
    pub extended: bool,
    pub shift: bool,
    pub control: bool,
    pub alt: bool,
    /// The Windows logo key
    pub win: bool,
    /// Caps Lock is on (toggled), not held
    pub caps_lock: bool,
    /// The character Windows makes of the key with these modifiers, when known (from `ToUnicodeEx`)
    pub character: Option<char>,
    pub layout: Layout,
    pub is_repeat: bool,
    /// Seconds since the system started, on the server's clock. None when not known
    pub time: Option<f64>,
}

impl WindowsKey {
    /// A key with no modifiers, no character given, on a Japanese keyboard
    pub fn new(vk: u16) -> Self {
        Self {
            vk,
            extended: false,
            shift: false,
            control: false,
            alt: false,
            win: false,
            caps_lock: false,
            character: None,
            layout: Layout::Japanese,
            is_repeat: false,
            time: None,
        }
    }
}

/// What to do with a key
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Translation {
    /// Send it to the server, which says whether it is the input method's
    Send(Key),
    /// A modifier on its own, or a key the server has no symbol for: the app's, without asking (as the Linux front ends
    /// do not send modifiers on their own)
    NotForInput,
}

/// X11 key symbols the server knows (`KeyTranslation.swift`), and the few more it is sent so that it decides on them
pub mod symbol {
    pub const SPACE: u32 = 0x20;
    pub const BACKSPACE: u32 = 0xFF08;
    pub const TAB: u32 = 0xFF09;
    pub const RETURN: u32 = 0xFF0D;
    pub const PAUSE: u32 = 0xFF13;
    pub const ESCAPE: u32 = 0xFF1B;
    pub const KANJI: u32 = 0xFF21;
    pub const MUHENKAN: u32 = 0xFF22;
    pub const HENKAN: u32 = 0xFF23;
    pub const HIRAGANA: u32 = 0xFF25;
    pub const KATAKANA: u32 = 0xFF26;
    pub const HIRAGANA_KATAKANA: u32 = 0xFF27;
    pub const ZENKAKU: u32 = 0xFF28;
    pub const HANKAKU: u32 = 0xFF29;
    pub const ZENKAKU_HANKAKU: u32 = 0xFF2A;
    pub const EISU_TOGGLE: u32 = 0xFF30;
    /// Lang1: Linux's name for the かな key of a keyboard that has it as Lang1
    pub const HANGUL: u32 = 0xFF31;
    /// Lang2: Linux's name for the 英数 key of a keyboard that has it as Lang2
    pub const HANGUL_HANJA: u32 = 0xFF34;
    pub const HOME: u32 = 0xFF50;
    pub const LEFT: u32 = 0xFF51;
    pub const UP: u32 = 0xFF52;
    pub const RIGHT: u32 = 0xFF53;
    pub const DOWN: u32 = 0xFF54;
    pub const PAGE_UP: u32 = 0xFF55;
    pub const PAGE_DOWN: u32 = 0xFF56;
    pub const END: u32 = 0xFF57;
    pub const PRINT: u32 = 0xFF61;
    pub const INSERT: u32 = 0xFF63;
    pub const MENU: u32 = 0xFF67;
    pub const KP_ENTER: u32 = 0xFF8D;
    pub const KP_MULTIPLY: u32 = 0xFFAA;
    pub const KP_ADD: u32 = 0xFFAB;
    pub const KP_SEPARATOR: u32 = 0xFFAC;
    pub const KP_SUBTRACT: u32 = 0xFFAD;
    pub const KP_DECIMAL: u32 = 0xFFAE;
    pub const KP_DIVIDE: u32 = 0xFFAF;
    pub const KP_0: u32 = 0xFFB0;
    pub const F1: u32 = 0xFFBE;
    pub const DELETE: u32 = 0xFFFF;
}

/// The key the server takes for a Windows key press
pub fn translate(key: &WindowsKey) -> Translation {
    if vk::is_modifier(key.vk) {
        return Translation::NotForInput;
    }
    let mut modifiers = 0;
    if key.shift {
        modifiers |= modifier::SHIFT;
    }
    if key.caps_lock {
        modifiers |= modifier::CAPS_LOCK;
    }
    if key.control {
        modifiers |= modifier::CONTROL;
    }
    if key.alt {
        modifiers |= modifier::ALT;
    }
    if key.win {
        modifiers |= modifier::SUPER;
    }
    let symbol = match named_symbol(key) {
        Some(symbol) => symbol,
        None => match character(key) {
            Some(character) => {
                // AltGr is Ctrl+Alt on Windows: the character it makes is typed, as Linux's ISO_Level3_Shift is no
                // modifier the server reads
                if key.control && key.alt && is_printable(key.character) {
                    modifiers &= !(modifier::CONTROL | modifier::ALT);
                }
                symbol_of(character)
            }
            None => return Translation::NotForInput,
        },
    };
    // VK_KANJI is the input method's own switch: the keyboard layout makes it only from Alt+` (English keyboard) and
    // Alt+半角/全角 (Japanese keyboard), and Microsoft IME switches on it in both (measured: Windows/docs/development.md).
    // It goes as 半角/全角 without the Alt that made it; Shift and Ctrl stay. No other key loses its Alt
    if key.vk == vk::KANJI {
        modifiers &= !modifier::ALT;
    }
    Translation::Send(Key { symbol, modifiers, is_repeat: key.is_repeat, time: key.time })
}

/// The symbol of a key that has no character of its own (and of the keypad's, which the server tells apart)
fn named_symbol(key: &WindowsKey) -> Option<u32> {
    use symbol::*;
    Some(match key.vk {
        vk::SPACE => SPACE,
        vk::RETURN if key.extended => KP_ENTER,
        vk::RETURN => RETURN,
        vk::TAB => TAB,
        vk::BACK => BACKSPACE,
        vk::DELETE => DELETE,
        vk::ESCAPE => ESCAPE,
        vk::LEFT => LEFT,
        vk::UP => UP,
        vk::RIGHT => RIGHT,
        vk::DOWN => DOWN,
        vk::HOME => HOME,
        vk::END => END,
        vk::PRIOR => PAGE_UP,
        vk::NEXT => PAGE_DOWN,
        vk::INSERT => INSERT,
        vk::PAUSE => PAUSE,
        vk::SNAPSHOT => PRINT,
        vk::APPS => MENU,
        f @ vk::F1..=vk::F12 => F1 + u32::from(f - vk::F1),
        // The keys of a Japanese keyboard
        vk::CONVERT => HENKAN,
        vk::NONCONVERT => MUHENKAN,
        // 半角/全角: two codes in turn (VK_DBE_SBCSCHAR, VK_DBE_DBCSCHAR); VK_KANJI is what some paths make of it
        vk::OEM_AUTO | vk::OEM_ENLW | vk::KANJI => ZENKAKU_HANKAKU,
        // カタカナ/ひらがな (VK_DBE_HIRAGANA), with Shift カタカナ (VK_DBE_KATAKANA); VK_KANA as the IMM names it
        vk::OEM_COPY | vk::KANA => HIRAGANA_KATAKANA,
        vk::OEM_FINISH => KATAKANA,
        // 英数 (VK_DBE_ALPHANUMERIC)
        vk::OEM_ATTN => EISU_TOGGLE,
        // The keys that turn the input method on and off (a Mac's かな and 英数, Lang1 and Lang2): as Linux names them
        vk::IME_ON => HANGUL,
        vk::IME_OFF => HANGUL_HANJA,
        // The keypad: its own symbols, whatever Num Lock makes of the digits
        n @ vk::NUMPAD0..=vk::NUMPAD9 => KP_0 + u32::from(n - vk::NUMPAD0),
        vk::MULTIPLY => KP_MULTIPLY,
        vk::ADD => KP_ADD,
        vk::SEPARATOR => KP_SEPARATOR,
        vk::SUBTRACT => KP_SUBTRACT,
        vk::DECIMAL => KP_DECIMAL,
        vk::DIVIDE => KP_DIVIDE,
        _ => return None,
    })
}

fn is_printable(character: Option<char>) -> bool {
    character.is_some_and(|character| !character.is_control())
}

/// The character of a key: the one Windows makes, unless Ctrl or Alt made a control character of it (or nothing), in
/// which case the layout's character with Shift applied, as an X11 key symbol is with Ctrl held
fn character(key: &WindowsKey) -> Option<char> {
    if key.vk == vk::PACKET {
        // A character put in by a program (SendInput with KEYEVENTF_UNICODE): only what it says
        return key.character.filter(|character| !character.is_control());
    }
    if is_printable(key.character) {
        return key.character;
    }
    layout_character(key.layout, key.vk, key.shift, key.caps_lock)
}

/// What a key of the layout types
pub fn layout_character(layout: Layout, code: u16, shift: bool, caps_lock: bool) -> Option<char> {
    if (u16::from(b'A')..=u16::from(b'Z')).contains(&code) {
        let upper = shift != caps_lock;
        let letter = code as u8 as char;
        return Some(if upper { letter } else { letter.to_ascii_lowercase() });
    }
    let (plain, shifted) = match (layout, code) {
        (_, c @ 0x30..=0x39) if !shift => return Some(c as u8 as char),
        (Layout::Us, c @ 0x30..=0x39) => (' ', b")!@#$%^&*("[usize::from(c - 0x30)] as char),
        // Shift+0 makes no character on a Japanese keyboard
        (Layout::Japanese, 0x30) => return None,
        (Layout::Japanese, c @ 0x31..=0x39) => (' ', b"!\"#$%&'()"[usize::from(c - 0x31)] as char),
        (Layout::Us, vk::OEM_1) => (';', ':'),
        (Layout::Us, vk::OEM_PLUS) => ('=', '+'),
        (Layout::Us, vk::OEM_MINUS) => ('-', '_'),
        (Layout::Us, vk::OEM_3) => ('`', '~'),
        (Layout::Us, vk::OEM_7) => ('\'', '"'),
        (Layout::Us, vk::OEM_5) => ('\\', '|'),
        (Layout::Us, vk::OEM_102) => ('\\', '|'),
        (Layout::Japanese, vk::OEM_1) => (':', '*'),
        (Layout::Japanese, vk::OEM_PLUS) => (';', '+'),
        (Layout::Japanese, vk::OEM_MINUS) => ('-', '='),
        (Layout::Japanese, vk::OEM_3) => ('@', '`'),
        (Layout::Japanese, vk::OEM_7) => ('^', '~'),
        // The ¥ key: Windows makes a backslash of it (shown as ¥ in Japanese fonts)
        (Layout::Japanese, vk::OEM_5) => ('\\', '|'),
        // The ろ key
        (Layout::Japanese, vk::OEM_102) => ('\\', '_'),
        (_, vk::OEM_COMMA) => (',', '<'),
        (_, vk::OEM_PERIOD) => ('.', '>'),
        (_, vk::OEM_2) => ('/', '?'),
        (_, vk::OEM_4) => ('[', '{'),
        (_, vk::OEM_6) => (']', '}'),
        _ => return None,
    };
    Some(if shift { shifted } else { plain })
}

/// The X11 key symbol of a character: Latin-1 as it is, any other by its code point (KeyTranslation.swift:86-100)
pub fn symbol_of(character: char) -> u32 {
    let code = u32::from(character);
    match code {
        0x20..=0x7E | 0xA0..=0xFF => code,
        _ => 0x0100_0000 + code,
    }
}
