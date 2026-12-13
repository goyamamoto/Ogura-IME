//! Windows keys as the server's keys, table by table.

use ogura_keys::{symbol, translate, vk, Layout, Translation, WindowsKey};
use ogura_protocol::modifier::{ALT, CAPS_LOCK, CONTROL, SHIFT, SUPER};

#[derive(Clone, Copy)]
struct Press {
    vk: u16,
    shift: bool,
    control: bool,
    alt: bool,
    extended: bool,
    character: Option<char>,
    layout: Layout,
}

fn press(vk: u16) -> Press {
    Press { vk, shift: false, control: false, alt: false, extended: false, character: None, layout: Layout::Japanese }
}

impl Press {
    fn shift(self) -> Self {
        Self { shift: true, ..self }
    }
    fn control(self) -> Self {
        Self { control: true, ..self }
    }
    fn alt(self) -> Self {
        Self { alt: true, ..self }
    }
    fn extended(self) -> Self {
        Self { extended: true, ..self }
    }
    fn us(self) -> Self {
        Self { layout: Layout::Us, ..self }
    }
    fn typing(self, character: char) -> Self {
        Self { character: Some(character), ..self }
    }
    fn key(self) -> WindowsKey {
        WindowsKey {
            shift: self.shift,
            control: self.control,
            alt: self.alt,
            extended: self.extended,
            character: self.character,
            layout: self.layout,
            ..WindowsKey::new(self.vk)
        }
    }
}

fn sent(press: Press) -> (u32, u32) {
    match translate(&press.key()) {
        Translation::Send(key) => (key.symbol, key.modifiers),
        Translation::NotForInput => panic!("vk {:#x} was not sent", press.vk),
    }
}

/// The symbols `KeyTranslation.swift` gives a meaning: lines 51-53 (変換, 無変換, 半角/全角) and its `named` table
/// (lines 110-132)
const SERVER_NAMED: &[u32] = &[
    0xFF23, 0xFF22, 0xFF2A, 0xFF28, 0xFF29, 0x20, 0xFF80, 0xFF0D, 0xFF8D, 0xFF09, 0xFE20, 0xFF89, 0xFF08, 0xFFFF,
    0xFF9F, 0xFF1B, 0xFF51, 0xFF96, 0xFF53, 0xFF98, 0xFF54, 0xFF99, 0xFF52, 0xFF97, 0xFF50, 0xFF95, 0xFF57, 0xFF9C,
    0xFF55, 0xFF9A, 0xFF56, 0xFF9B, 0xFFC3, 0xFFC4, 0xFFC5, 0xFFC6, 0xFFC7, 0xFF30, 0xFF25, 0xFF26, 0xFF27, 0xFF31,
    0xFF34, 0xFFAF, 0xFFAC, 0xFFAE,
];

#[test]
fn keys_without_a_character() {
    let table: &[(u16, u32)] = &[
        (vk::SPACE, 0x20),
        (vk::RETURN, 0xFF0D),
        (vk::BACK, 0xFF08),
        (vk::DELETE, 0xFFFF),
        (vk::ESCAPE, 0xFF1B),
        (vk::TAB, 0xFF09),
        (vk::LEFT, 0xFF51),
        (vk::UP, 0xFF52),
        (vk::RIGHT, 0xFF53),
        (vk::DOWN, 0xFF54),
        (vk::HOME, 0xFF50),
        (vk::END, 0xFF57),
        (vk::PRIOR, 0xFF55),
        (vk::NEXT, 0xFF56),
        (vk::F6, 0xFFC3),
        (vk::F7, 0xFFC4),
        (vk::F8, 0xFFC5),
        (vk::F9, 0xFFC6),
        (vk::F10, 0xFFC7),
    ];
    for &(code, expected) in table {
        assert_eq!(sent(press(code)), (expected, 0), "vk {code:#x}");
        assert!(SERVER_NAMED.contains(&expected), "the server knows {expected:#x}");
        // The same with the modifiers the server reads
        assert_eq!(sent(press(code).shift()), (expected, SHIFT), "Shift+vk {code:#x}");
        assert_eq!(sent(press(code).control()), (expected, CONTROL), "Ctrl+vk {code:#x}");
        assert_eq!(sent(press(code).alt()), (expected, ALT), "Alt+vk {code:#x}");
        assert_eq!(sent(press(code).us()), (expected, 0), "the layout does not matter for vk {code:#x}");
    }
    // The keypad's Enter is VK_RETURN with the extended flag
    assert_eq!(sent(press(vk::RETURN).extended()), (0xFF8D, 0));
}

#[test]
fn keys_of_a_japanese_keyboard() {
    let table: &[(u16, u32)] = &[
        (vk::CONVERT, symbol::HENKAN),
        (vk::NONCONVERT, symbol::MUHENKAN),
        (vk::OEM_AUTO, symbol::ZENKAKU_HANKAKU),
        (vk::OEM_ENLW, symbol::ZENKAKU_HANKAKU),
        (vk::KANJI, symbol::ZENKAKU_HANKAKU),
        (vk::OEM_COPY, symbol::HIRAGANA_KATAKANA),
        (vk::KANA, symbol::HIRAGANA_KATAKANA),
        (vk::OEM_FINISH, symbol::KATAKANA),
        (vk::OEM_ATTN, symbol::EISU_TOGGLE),
        (vk::IME_ON, symbol::HANGUL),
        (vk::IME_OFF, symbol::HANGUL_HANJA),
    ];
    for &(code, expected) in table {
        assert_eq!(sent(press(code)), (expected, 0), "vk {code:#x}");
        assert!(SERVER_NAMED.contains(&expected), "the server knows {expected:#x}");
        assert_eq!(sent(press(code).shift()), (expected, SHIFT), "Shift+vk {code:#x}");
    }
}

#[test]
fn letters() {
    for code in u16::from(b'A')..=u16::from(b'Z') {
        let lower = u32::from(code) + 0x20;
        assert_eq!(sent(press(code)), (lower, 0));
        assert_eq!(sent(press(code).shift()), (u32::from(code), SHIFT));
        assert_eq!(sent(press(code).us()), (lower, 0));
        // Ctrl+U is u with Control, as X11 has it (ServerTests: `event(0x75, 4)`), whatever character Windows made of it
        let control_character = char::from_u32(u32::from(code) - 0x40).unwrap();
        assert_eq!(sent(press(code).control().typing(control_character)), (lower, CONTROL));
        assert_eq!(sent(press(code).control().shift()), (u32::from(code), CONTROL | SHIFT));
        assert_eq!(sent(press(code).alt()), (lower, ALT));
    }
    // Caps Lock makes capitals, and Shift with it small letters, with the Lock bit
    let caps = WindowsKey { caps_lock: true, ..WindowsKey::new(u16::from(b'A')) };
    assert_eq!(translate(&caps), Translation::Send(ogura_protocol::Key { symbol: 0x41, modifiers: CAPS_LOCK, is_repeat: false, time: None }));
    let caps_shift = WindowsKey { caps_lock: true, shift: true, ..WindowsKey::new(u16::from(b'A')) };
    assert!(matches!(translate(&caps_shift), Translation::Send(key) if key.symbol == 0x61 && key.modifiers == CAPS_LOCK | SHIFT));
}

#[test]
fn digits() {
    for digit in 0..10u16 {
        let code = 0x30 + digit;
        assert_eq!(sent(press(code)), (u32::from(code), 0));
        assert_eq!(sent(press(code).us()), (u32::from(code), 0));
    }
    let japanese = "!\"#$%&'()";
    for (index, character) in japanese.chars().enumerate() {
        assert_eq!(sent(press(0x31 + index as u16).shift()), (u32::from(character), SHIFT));
    }
    let us = ")!@#$%^&*(";
    for (index, character) in us.chars().enumerate() {
        assert_eq!(sent(press(0x30 + index as u16).shift().us()), (u32::from(character), SHIFT));
    }
    // Shift+0 types nothing on a Japanese keyboard
    assert_eq!(translate(&press(0x30).shift().key()), Translation::NotForInput);
}

#[test]
fn punctuation_on_a_japanese_keyboard() {
    let table: &[(u16, char, char)] = &[
        (vk::OEM_MINUS, '-', '='),
        (vk::OEM_7, '^', '~'),
        (vk::OEM_5, '\\', '|'),
        (vk::OEM_3, '@', '`'),
        (vk::OEM_4, '[', '{'),
        (vk::OEM_PLUS, ';', '+'),
        (vk::OEM_1, ':', '*'),
        (vk::OEM_6, ']', '}'),
        (vk::OEM_COMMA, ',', '<'),
        (vk::OEM_PERIOD, '.', '>'),
        (vk::OEM_2, '/', '?'),
        (vk::OEM_102, '\\', '_'),
    ];
    for &(code, plain, shifted) in table {
        assert_eq!(sent(press(code)), (u32::from(plain), 0), "vk {code:#x}");
        assert_eq!(sent(press(code).shift()), (u32::from(shifted), SHIFT), "Shift+vk {code:#x}");
    }
}

#[test]
fn punctuation_on_a_us_keyboard() {
    let table: &[(u16, char, char)] = &[
        (vk::OEM_MINUS, '-', '_'),
        (vk::OEM_PLUS, '=', '+'),
        (vk::OEM_4, '[', '{'),
        (vk::OEM_6, ']', '}'),
        (vk::OEM_5, '\\', '|'),
        (vk::OEM_1, ';', ':'),
        (vk::OEM_7, '\'', '"'),
        (vk::OEM_3, '`', '~'),
        (vk::OEM_COMMA, ',', '<'),
        (vk::OEM_PERIOD, '.', '>'),
        (vk::OEM_2, '/', '?'),
    ];
    for &(code, plain, shifted) in table {
        assert_eq!(sent(press(code).us()), (u32::from(plain), 0), "vk {code:#x}");
        assert_eq!(sent(press(code).us().shift()), (u32::from(shifted), SHIFT), "Shift+vk {code:#x}");
    }
}

#[test]
fn the_character_windows_made_comes_first() {
    // Whatever the table says, the character ToUnicodeEx gave is the key's (another layout, a dead key's result)
    assert_eq!(sent(press(vk::OEM_7).typing('ä')), (0xE4, 0), "Latin-1 as it is");
    assert_eq!(sent(press(vk::OEM_102).typing('ろ')), (0x0100_308D, 0), "beyond Latin-1 by its code point");
    assert_eq!(sent(press(vk::OEM_5).typing('¥')), (0xA5, 0));
    // AltGr (Ctrl+Alt) characters are typed without the modifiers
    assert_eq!(sent(press(u16::from(b'E')).control().alt().typing('€')), (0x0100_20AC, 0));
    // A control character (Ctrl+[ makes ESC) is not taken
    assert_eq!(sent(press(vk::OEM_4).control().typing('\u{1B}')), (u32::from('['), CONTROL));
}

#[test]
fn the_keypad() {
    for digit in 0..10u16 {
        assert_eq!(sent(press(vk::NUMPAD0 + digit).typing(char::from(b'0' + digit as u8))), (0xFFB0 + u32::from(digit), 0));
    }
    let table: &[(u16, u32)] = &[
        (vk::MULTIPLY, 0xFFAA),
        (vk::ADD, 0xFFAB),
        (vk::SEPARATOR, 0xFFAC),
        (vk::SUBTRACT, 0xFFAD),
        (vk::DECIMAL, 0xFFAE),
        (vk::DIVIDE, 0xFFAF),
    ];
    for &(code, expected) in table {
        assert_eq!(sent(press(code)), (expected, 0), "vk {code:#x}");
    }
}

#[test]
fn modifiers_alone_and_unknown_keys_are_not_sent() {
    for code in [
        vk::SHIFT,
        vk::CONTROL,
        vk::MENU,
        vk::LSHIFT,
        vk::RSHIFT,
        vk::LCONTROL,
        vk::RCONTROL,
        vk::LMENU,
        vk::RMENU,
        vk::LWIN,
        vk::RWIN,
        vk::CAPITAL,
        vk::NUMLOCK,
        vk::SCROLL,
    ] {
        assert_eq!(translate(&press(code).key()), Translation::NotForInput, "vk {code:#x}");
    }
    assert_eq!(translate(&press(0xFF).key()), Translation::NotForInput);
    assert_eq!(translate(&press(vk::PROCESSKEY).key()), Translation::NotForInput);
    // A program's character is sent as that character, and without one there is nothing to send
    assert_eq!(sent(press(vk::PACKET).typing('あ')), (0x0100_3042, 0));
    assert_eq!(translate(&press(vk::PACKET).key()), Translation::NotForInput);
}

#[test]
fn the_windows_key_is_super() {
    let key = WindowsKey { win: true, ..WindowsKey::new(u16::from(b'D')) };
    assert!(matches!(translate(&key), Translation::Send(key) if key.modifiers == SUPER));
}

#[test]
fn keys_the_server_decides_on_but_gives_no_meaning() {
    // Sent as Linux sends them; the server answers that they are the app's (KeyTranslation.swift:66-68)
    for (code, expected) in [(vk::F1, 0xFFBE), (vk::F12, 0xFFC9), (vk::INSERT, 0xFF63), (vk::APPS, 0xFF67)] {
        assert_eq!(sent(press(code)), (expected, 0));
        assert!(!SERVER_NAMED.contains(&expected));
    }
}

#[test]
fn repeat_and_time_are_carried() {
    let key = WindowsKey { is_repeat: true, time: Some(3.25), ..WindowsKey::new(vk::BACK) };
    assert_eq!(translate(&key), Translation::Send(ogura_protocol::Key { symbol: 0xFF08, modifiers: 0, is_repeat: true, time: Some(3.25) }));
}

/// VK_KANJI (Alt+半角/全角 on a Japanese keyboard, Alt+` on an English one) is the input method's switch: 半角/全角
/// without the Alt that made it. Shift and Ctrl stay; every other key keeps its Alt (the app's menus and shortcuts)
#[test]
fn the_kanji_key_loses_its_alt_and_no_other_key_does() {
    assert_eq!(sent(press(vk::KANJI).alt()), (symbol::ZENKAKU_HANKAKU, 0));
    assert_eq!(sent(press(vk::KANJI).alt().us()), (symbol::ZENKAKU_HANKAKU, 0));
    assert_eq!(sent(press(vk::KANJI).alt().shift()), (symbol::ZENKAKU_HANKAKU, SHIFT));
    assert_eq!(sent(press(vk::KANJI).alt().control()), (symbol::ZENKAKU_HANKAKU, CONTROL));
    // Alt stays: a letter (a menu's shortcut), ` of an English keyboard, 半角/全角's own codes, the other Japanese keys
    assert_eq!(sent(press(u16::from(b'F')).alt().typing('f')), (u32::from(b'f'), ALT));
    assert_eq!(sent(press(vk::OEM_3).alt().us().typing('`')), (0x60, ALT));
    for code in [vk::OEM_AUTO, vk::OEM_ENLW, vk::OEM_COPY, vk::CONVERT, vk::NONCONVERT, vk::OEM_ATTN, vk::IME_ON] {
        let (_, modifiers) = sent(press(code).alt());
        assert_eq!(modifiers & ALT, ALT, "Alt+vk {code:#x} keeps its Alt");
    }
    assert_eq!(sent(press(vk::F1 + 3).alt()).1, ALT);
}
