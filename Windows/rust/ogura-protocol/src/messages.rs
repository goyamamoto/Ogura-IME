//! The messages (`Protocol.swift`, and `LinuxKey` in `KeyTranslation.swift`)

use serde::{Deserialize, Serialize};

/// What a request asks (`Request.Kind`)
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Kind {
    /// First on a connection: `version`
    Hello,
    /// A key pressed in the input `context`: `key`, with `surrounding` when the app tells it
    Key,
    /// The input got the focus
    FocusIn,
    /// The input lost the focus: what it shows is committed
    FocusOut,
    /// The app took the text being typed away (moved the cursor by mouse, say): commits what it shows
    Commit,
    /// A candidate picked with the mouse: `row`
    Pick,
    /// Japanese or Latin input: `mode`
    Mode,
    /// The input is gone
    Close,
    /// The user's settings, after hello and whenever they change: `settings`
    Settings,
}

/// A front end's request (`Request`)
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Request {
    pub id: i64,
    pub kind: Kind,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub context: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub version: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<Key>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub surrounding: Option<Surrounding>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub row: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<Mode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub settings: Option<Settings>,
}

impl Request {
    /// A request with nothing but its number, kind and input
    pub fn new(id: i64, kind: Kind, context: Option<String>) -> Self {
        Self { id, kind, context, version: None, key: None, surrounding: None, row: None, mode: None, settings: None }
    }

    pub fn hello(id: i64) -> Self {
        Self { version: Some(crate::VERSION), ..Self::new(id, Kind::Hello, None) }
    }

    pub fn key(id: i64, context: impl Into<String>, key: Key, surrounding: Option<Surrounding>) -> Self {
        Self { key: Some(key), surrounding, ..Self::new(id, Kind::Key, Some(context.into())) }
    }

    pub fn pick(id: i64, context: impl Into<String>, row: i64) -> Self {
        Self { row: Some(row), ..Self::new(id, Kind::Pick, Some(context.into())) }
    }

    pub fn mode(id: i64, context: impl Into<String>, mode: Mode) -> Self {
        Self { mode: Some(mode), ..Self::new(id, Kind::Mode, Some(context.into())) }
    }

    pub fn settings(id: i64, settings: Settings) -> Self {
        Self { settings: Some(settings), ..Self::new(id, Kind::Settings, None) }
    }
}

/// A key as the server takes it today: an X11 key symbol (the layout and Shift already applied) and X11's modifier bits
/// (`LinuxKey`). `isRepeat` is not optional on the Swift side: it is always sent
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Key {
    pub symbol: u32,
    pub modifiers: u32,
    pub is_repeat: bool,
    /// When it was pressed, in seconds since the system started. None when not known
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub time: Option<f64>,
}

/// X11's modifier bits (`LinuxKey.Modifier`)
pub mod modifier {
    pub const SHIFT: u32 = 1 << 0;
    pub const CAPS_LOCK: u32 = 1 << 1;
    pub const CONTROL: u32 = 1 << 2;
    /// Mod1
    pub const ALT: u32 = 1 << 3;
    /// Mod4
    pub const SUPER: u32 = 1 << 6;
}

/// The settings the front end keeps and its user changes. What is missing stays as it is (`Settings`)
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub live_conversion: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keys: Option<KeyStyle>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub half_width_space: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub half_width_symbols: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub punctuation: Option<Punctuation>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub learning: Option<Learning>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<Model>,
    /// Absent: `Convert`
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub henkan_keys: Option<HenkanKeys>,
}

/// `Settings.Keys`
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum KeyStyle {
    #[serde(rename = "msIME")]
    MsIme,
    #[serde(rename = "macOS")]
    MacOs,
}

/// `Settings.Punctuation`
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Punctuation {
    /// 、。
    Japanese,
    /// ，。
    CommaKuten,
    /// 、．
    ToutenPeriod,
    /// ，．
    Western,
}

/// `Settings.Learning`
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Learning {
    InputAndOutput,
    OnlyOutput,
    Nothing,
}

/// `Settings.Model`
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Model {
    Genmai,
    Zenz,
}

/// `Settings.HenkanKeys`: what the 変換 and 無変換 keys do
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum HenkanKeys {
    /// 変換 converts (as Space), 無変換 makes katakana
    Convert,
    /// 変換 is the かな key (hiragana) and 無変換 the 英数 key (Latin letters)
    SwitchMode,
}

/// The text around the cursor, no more than the conversion reads (`Surrounding`)
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Surrounding {
    pub left: String,
    pub right: String,
}

/// `Mode`
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Mode {
    Japanese,
    Latin,
}

/// The server's answer to a request, or an update of its own (`Reply`)
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Reply {
    /// The request answered. None in an update the server sends of its own
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub context: Option<String>,
    /// Whether the key was the input method's. When not, the app gets it (after `commits`)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub handled: Option<bool>,
    /// Text to put in the app, in order, before showing `view`
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub commits: Option<Vec<String>>,
    /// What to show now
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub view: Option<View>,
    /// Why the request could not be answered
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl Reply {
    /// An update the server sent of its own, not an answer
    pub fn is_update(&self) -> bool {
        self.id.is_none() && self.error.is_none()
    }
}

/// What an input shows (`View`)
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct View {
    /// The text being typed, not yet in the app
    pub preedit: Vec<Part>,
    /// The cursor in it, counted in Unicode scalars
    pub cursor: i64,
    pub candidates: Vec<Candidate>,
    /// The candidate chosen, when one is
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected: Option<i64>,
    /// Whether the candidates are numbered (number keys pick them)
    pub numbered: bool,
    /// How many candidates a page has
    pub page_size: i64,
    pub mode: Mode,
}

impl View {
    /// The whole text being typed
    pub fn text(&self) -> String {
        self.preedit.iter().map(|part| part.text.as_str()).collect()
    }
}

/// A piece of the text being typed (`View.Part`)
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Part {
    pub text: String,
    pub style: Style,
}

/// `View.Part.Style`
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Style {
    Plain,
    /// The clause being converted
    Focused,
    /// The other clauses
    Unfocused,
}

/// `View.Candidate`
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Candidate {
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub note: Option<String>,
}
