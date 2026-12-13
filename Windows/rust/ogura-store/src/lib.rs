//! Where Ogura's settings are kept on Windows, and how they map to the server's `Settings` (the protocol's).
//!
//! The store is `HKCU\Software\Ogura`, one value per setting, named as the protocol names the setting: a switch as a
//! DWORD (0 or 1), a choice as a string, the protocol's name of the choice (`"western"`, `"switchMode"`). A value that
//! is absent, of the wrong type or not one of the choices is taken as absent: the server's default, and nothing is sent
//! for it, so a PC whose settings were never changed sends the server nothing. The text service (ogura_tsf.dll) reads
//! the store and sends it after each greeting; the settings program (ogura-settings.exe) writes it. Both use this
//! crate, so the names exist once.
//!
//! The mapping is plain functions over a reader of values, tested without a registry; `registry` (Windows only) is the
//! reader and writer of the real store.

use ogura_protocol::Settings;
use serde_json::Value as Json;

#[cfg(windows)]
pub mod registry;
#[cfg(windows)]
pub mod server;

/// The key under HKEY_CURRENT_USER (the text service's `KeyLog` and `StartLog` are there too)
pub const KEY: &str = "Software\\Ogura";

/// A value as the registry keeps it
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Stored {
    /// REG_DWORD
    Number(u32),
    /// REG_SZ
    Text(String),
}

/// The settings the store holds, by the protocol's names: the server applies each of them for the whole process on
/// Windows as on Linux (Linux/server SettingsApplication.swift, Engine.apply)
pub const NAMES: [&str; 8] =
    ["liveConversion", "keys", "halfWidthSpace", "halfWidthSymbols", "punctuation", "learning", "model", "henkanKeys"];

/// The settings in the store, read with `read` (a value by its name; None when it is not there)
pub fn settings(read: impl Fn(&str) -> Option<Stored>) -> Settings {
    Settings {
        live_conversion: switch(read("liveConversion")),
        keys: choice(read("keys")),
        half_width_space: switch(read("halfWidthSpace")),
        half_width_symbols: switch(read("halfWidthSymbols")),
        punctuation: choice(read("punctuation")),
        learning: choice(read("learning")),
        model: choice(read("model")),
        henkan_keys: choice(read("henkanKeys")),
    }
}

/// The values that keep `settings`, by name, for every name in `NAMES`: None where the setting is absent (the value is
/// then removed, and the server's default holds)
pub fn values(settings: &Settings) -> Vec<(&'static str, Option<Stored>)> {
    vec![
        ("liveConversion", settings.live_conversion.map(number)),
        ("keys", settings.keys.as_ref().and_then(text)),
        ("halfWidthSpace", settings.half_width_space.map(number)),
        ("halfWidthSymbols", settings.half_width_symbols.map(number)),
        ("punctuation", settings.punctuation.as_ref().and_then(text)),
        ("learning", settings.learning.as_ref().and_then(text)),
        ("model", settings.model.as_ref().and_then(text)),
        ("henkanKeys", settings.henkan_keys.as_ref().and_then(text)),
    ]
}

/// What the server does when a setting is absent (Core's defaults, Core/Sources/Core/Configs of this tree, and HenkanKeys'):
/// what the settings window shows for it. Not the Linux front ends' defaults, which they always send: Core's spaces and
/// symbols are full width, theirs half width
pub const SERVER_DEFAULTS: Settings = Settings {
    live_conversion: Some(true),
    keys: Some(ogura_protocol::KeyStyle::MsIme),
    half_width_space: Some(false),
    half_width_symbols: Some(false),
    punctuation: Some(ogura_protocol::Punctuation::Japanese),
    learning: Some(ogura_protocol::Learning::InputAndOutput),
    model: Some(ogura_protocol::Model::Genmai),
    henkan_keys: Some(ogura_protocol::HenkanKeys::Convert),
};

/// `settings` with each absent one as the server has it (`SERVER_DEFAULTS`)
pub fn in_effect(settings: &Settings) -> Settings {
    let defaults = SERVER_DEFAULTS;
    Settings {
        live_conversion: settings.live_conversion.or(defaults.live_conversion),
        keys: settings.keys.or(defaults.keys),
        half_width_space: settings.half_width_space.or(defaults.half_width_space),
        half_width_symbols: settings.half_width_symbols.or(defaults.half_width_symbols),
        punctuation: settings.punctuation.or(defaults.punctuation),
        learning: settings.learning.or(defaults.learning),
        model: settings.model.or(defaults.model),
        henkan_keys: settings.henkan_keys.or(defaults.henkan_keys),
    }
}

/// Whether nothing is set: an untouched store, which the text service does not send
pub fn is_empty(settings: &Settings) -> bool {
    *settings == Settings::default()
}

fn switch(value: Option<Stored>) -> Option<bool> {
    match value? {
        Stored::Number(0) => Some(false),
        Stored::Number(1) => Some(true),
        _ => None,
    }
}

fn number(on: bool) -> Stored {
    Stored::Number(u32::from(on))
}

/// A choice by the protocol's name of it (the same names the server reads)
fn choice<T: serde::de::DeserializeOwned>(value: Option<Stored>) -> Option<T> {
    match value? {
        Stored::Text(name) => serde_json::from_value(Json::String(name)).ok(),
        Stored::Number(_) => None,
    }
}

fn text<T: serde::Serialize>(choice: &T) -> Option<Stored> {
    match serde_json::to_value(choice).ok()? {
        Json::String(name) => Some(Stored::Text(name)),
        _ => None,
    }
}
