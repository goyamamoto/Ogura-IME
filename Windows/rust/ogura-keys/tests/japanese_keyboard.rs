//! The keys of a Japanese 106/109 keyboard as measured on Windows 11 (Japanese layout, keys sent by scan code with
//! SendInput), and the message the text service sends the server for each: the key request of protocol v1, as Linux's
//! front ends send the same key.
//!
//! The text service keeps no state of the input: the message for a key is the same whether nothing is being typed, a
//! reading is being typed, or a clause is being converted. What the key then does in each state is the server's (Core's
//! MS-IME keys, `Linux/server/Sources/OguraEngine/Input.swift`); tests/japanese-keys.ps1 checks it in Notepad against
//! ogura-cli, row by row (tests/japanese-keys.tsv):
//!
//! What each key did there (the Notepad check, all 48 rows equal to ogura-cli):
//!
//! | Key                        | nothing typed       | typing (きしゃ)                         | converting (汽車)                 |
//! | -------------------------- | ------------------- | -------------------------------------- | -------------------------------- |
//! | 変換                        | the app's           | converts, as Space                      | the next candidate, as Space     |
//! | 無変換                      | the app's           | キシャ, then ｷｼｬ (then hiragana)         | the same                         |
//! | 半角/全角                   | hiragana ⇄ Latin    | commits, then Latin                     | commits, then Latin              |
//! | カタカナ/ひらがな (and Shift) | hiragana            | nothing changes                         | nothing changes                  |
//! | 英数                        | Latin               | the reading stays, letters go on Latin; twice: the reading as Latin (kisya) | letters go on Latin |
//! | IME On / IME Off           | as かな / as 英数     | as かな / as 英数                        | as かな / as 英数                 |
//! | Alt+半角/全角 (and Alt+` of an English keyboard) | as 半角/全角 | as 半角/全角 | as 半角/全角          |
//! | Alt+カタカナ/ひらがな, Shift+英数 (Caps Lock) | the system's: nothing in Ogura | the same | the same              |

use ogura_keys::{translate, Translation, WindowsKey};
use ogura_protocol::Request;

/// One measured key: the virtual-key code the text service got, the modifiers held, and the message it is to send
struct Measured {
    name: &'static str,
    /// Set 1 scan code sent (SendInput, KEYEVENTF_SCANCODE)
    scan: u16,
    vk: u16,
    shift: bool,
    alt: bool,
    /// The request's "key" as JSON, or None when the key is not sent
    message: Option<&'static str>,
}

const MEASURED: &[Measured] = &[
    // 半角/全角: two codes in turn, VK_OEM_ENLW then VK_OEM_AUTO (the layout toggles them), never VK_KANJI alone
    Measured { name: "半角/全角 (first)", scan: 0x29, vk: 0xF4, shift: false, alt: false, message: Some(r#"{"symbol":65322,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "半角/全角 (second)", scan: 0x29, vk: 0xF3, shift: false, alt: false, message: Some(r#"{"symbol":65322,"modifiers":0,"isRepeat":false}"#) },
    // Alt+半角/全角 is VK_KANJI: the input method's switch, sent as 半角/全角 without the Alt (Microsoft IME switches on it
    // too, measured)
    Measured { name: "Alt+半角/全角", scan: 0x29, vk: 0x19, shift: false, alt: true, message: Some(r#"{"symbol":65322,"modifiers":0,"isRepeat":false}"#) },
    // The English keyboard (101/102, kbd101.dll): Alt+` is VK_KANJI as well, the same key event; ` alone is VK_OEM_3
    Measured { name: "Alt+` (English keyboard)", scan: 0x29, vk: 0x19, shift: false, alt: true, message: Some(r#"{"symbol":65322,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "変換", scan: 0x79, vk: 0x1C, shift: false, alt: false, message: Some(r#"{"symbol":65315,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "無変換", scan: 0x7B, vk: 0x1D, shift: false, alt: false, message: Some(r#"{"symbol":65314,"modifiers":0,"isRepeat":false}"#) },
    // カタカナ/ひらがな: VK_OEM_COPY; with Shift VK_OEM_FINISH (カタカナ); with Alt 0xF6 and 0xF5 in turn (MS-IME's romaji
    // input on and off), not sent
    Measured { name: "カタカナ/ひらがな", scan: 0x70, vk: 0xF2, shift: false, alt: false, message: Some(r#"{"symbol":65319,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "Shift+カタカナ/ひらがな", scan: 0x70, vk: 0xF1, shift: true, alt: false, message: Some(r#"{"symbol":65318,"modifiers":1,"isRepeat":false}"#) },
    Measured { name: "Alt+カタカナ/ひらがな (first)", scan: 0x70, vk: 0xF6, shift: false, alt: true, message: None },
    Measured { name: "Alt+カタカナ/ひらがな (second)", scan: 0x70, vk: 0xF5, shift: false, alt: true, message: None },
    // 英数 (the Caps Lock key of a Japanese keyboard): VK_OEM_ATTN; with Shift VK_CAPITAL, Caps Lock, the system's
    Measured { name: "英数", scan: 0x3A, vk: 0xF0, shift: false, alt: false, message: Some(r#"{"symbol":65328,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "Shift+英数", scan: 0x3A, vk: 0x14, shift: true, alt: false, message: None },
    // Lang1 and Lang2 (a Mac's かな and 英数, and other keyboards'): VK_IME_ON and VK_IME_OFF on the Japanese layout. Sent
    // by scan code 0x72 and 0x71 (the text service sees 0xF2 and 0xF1); some virtual keyboards do not pass them
    Measured { name: "IME On (Lang1)", scan: 0x72, vk: 0x16, shift: false, alt: false, message: Some(r#"{"symbol":65329,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "IME Off (Lang2)", scan: 0x71, vk: 0x1A, shift: false, alt: false, message: Some(r#"{"symbol":65332,"modifiers":0,"isRepeat":false}"#) },
    // ¥ (left of Backspace) and ろ (left of the right Shift): VK_OEM_5 and VK_OEM_102, both a backslash on the Japanese
    // layout. Linux's jp layout makes a backslash of both keys too (the keysym backslash; with Shift bar and underscore),
    // so they are sent as Linux sends them, in hiragana and in Latin letters alike; what the server makes of the
    // backslash is Core's: on Windows ￥ in hiragana with full-width symbols and a backslash in Latin letters, as
    // Microsoft IME types them (Config.YenSignInJapaneseOnly, on by default in the Windows server)
    Measured { name: "¥", scan: 0x7D, vk: 0xDC, shift: false, alt: false, message: Some(r#"{"symbol":92,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "Shift+¥", scan: 0x7D, vk: 0xDC, shift: true, alt: false, message: Some(r#"{"symbol":124,"modifiers":1,"isRepeat":false}"#) },
    Measured { name: "ろ", scan: 0x73, vk: 0xE2, shift: false, alt: false, message: Some(r#"{"symbol":92,"modifiers":0,"isRepeat":false}"#) },
    Measured { name: "Shift+ろ", scan: 0x73, vk: 0xE2, shift: true, alt: false, message: Some(r#"{"symbol":95,"modifiers":1,"isRepeat":false}"#) },
];

#[test]
fn each_measured_key_sends_what_linux_sends_for_it() {
    for key in MEASURED {
        let windows_key = WindowsKey { shift: key.shift, alt: key.alt, ..WindowsKey::new(key.vk) };
        let message = match translate(&windows_key) {
            Translation::Send(sent) => {
                let request = serde_json::to_value(Request::key(7, "input", sent, None)).unwrap();
                assert_eq!(request["kind"], "key", "{}", key.name);
                assert_eq!(request["context"], "input", "{}", key.name);
                Some(request["key"].clone())
            }
            Translation::NotForInput => None,
        };
        let expected = key.message.map(|json| serde_json::from_str::<serde_json::Value>(json).unwrap());
        assert_eq!(message, expected, "{} (scan {:#04x}, vk {:#04x})", key.name, key.scan, key.vk);
    }
}

/// The symbols are those the Linux front ends send for the same keys (X11's names, xkb's jp layout and pc symbols), so
/// that the server, which decides, gets the same key from both
#[test]
fn the_symbols_are_x11_names_of_the_same_keys() {
    let x11: &[(&str, u32)] = &[
        ("Zenkaku_Hankaku", 0xFF2A),
        ("Henkan_Mode", 0xFF23),
        ("Muhenkan", 0xFF22),
        ("Hiragana_Katakana", 0xFF27),
        ("Katakana", 0xFF26),
        ("Eisu_toggle", 0xFF30),
        ("Hangul (Lang1)", 0xFF31),
        ("Hangul_Hanja (Lang2)", 0xFF34),
        ("backslash", 0x5C),
        ("bar", 0x7C),
        ("underscore", 0x5F),
    ];
    let sent: Vec<u32> = MEASURED
        .iter()
        .filter_map(|key| key.message)
        .map(|json| serde_json::from_str::<serde_json::Value>(json).unwrap()["symbol"].as_u64().unwrap() as u32)
        .collect();
    for symbol in sent {
        assert!(x11.iter().any(|(_, code)| *code == symbol), "{symbol:#x} is an X11 key symbol of a Japanese key");
    }
}
