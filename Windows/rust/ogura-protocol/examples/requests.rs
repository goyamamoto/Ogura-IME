//! Prints one request of each kind as this crate writes it, a JSON value a line: for checking that the Swift server's
//! `JSONDecoder` reads them (feed the lines to a program built from the server's `Protocol.swift`)

use ogura_protocol::*;

fn main() {
    let key = Key { symbol: 0x61, modifiers: 0, is_repeat: false, time: None };
    let timed = Key { symbol: 0xFF2A, modifiers: modifier::SHIFT | modifier::CONTROL, is_repeat: true, time: Some(12.5) };
    let surrounding = Surrounding { left: "前の文。".into(), right: "後ろの文".into() };
    let settings = Settings {
        live_conversion: Some(true),
        keys: Some(KeyStyle::MsIme),
        half_width_space: Some(false),
        half_width_symbols: Some(true),
        punctuation: Some(Punctuation::ToutenPeriod),
        learning: Some(Learning::OnlyOutput),
        model: Some(Model::Zenz),
        henkan_keys: Some(HenkanKeys::SwitchMode),
    };
    let requests = [
        Request::hello(1),
        Request::settings(2, settings),
        Request::settings(3, Settings { keys: Some(KeyStyle::MacOs), ..Settings::default() }),
        Request::key(4, "doc-1", key, None),
        Request::key(5, "doc-1", timed, Some(surrounding)),
        Request::new(6, Kind::FocusIn, Some("doc-1".into())),
        Request::new(7, Kind::FocusOut, Some("doc-1".into())),
        Request::new(8, Kind::Commit, Some("doc-1".into())),
        Request::pick(9, "doc-1", 3),
        Request::mode(10, "doc-1", Mode::Latin),
        Request::new(11, Kind::Close, Some("doc-1".into())),
    ];
    for request in requests {
        println!("{}", serde_json::to_string(&request).expect("a request is JSON"));
    }
}
