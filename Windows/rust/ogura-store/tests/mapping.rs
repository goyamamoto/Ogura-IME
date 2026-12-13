use std::collections::HashMap;

use ogura_protocol::{HenkanKeys, KeyStyle, Learning, Model, Punctuation, Settings};
use ogura_store::{in_effect, is_empty, settings, values, Stored, NAMES, SERVER_DEFAULTS};

fn store(pairs: &[(&str, Stored)]) -> HashMap<String, Stored> {
    pairs.iter().map(|(name, value)| (name.to_string(), value.clone())).collect()
}

fn read(store: &HashMap<String, Stored>) -> Settings {
    settings(|name| store.get(name).cloned())
}

fn text(name: &str) -> Stored {
    Stored::Text(name.into())
}

#[test]
fn an_empty_store_is_all_absent_and_sends_nothing() {
    let read = read(&HashMap::new());
    assert_eq!(read, Settings::default());
    assert!(is_empty(&read));
}

#[test]
fn switches_are_dwords_of_zero_or_one() {
    for name in ["liveConversion", "halfWidthSpace", "halfWidthSymbols"] {
        let on = read(&store(&[(name, Stored::Number(1))]));
        let off = read(&store(&[(name, Stored::Number(0))]));
        let get = |settings: &Settings| match name {
            "liveConversion" => settings.live_conversion,
            "halfWidthSpace" => settings.half_width_space,
            _ => settings.half_width_symbols,
        };
        assert_eq!((get(&on), get(&off)), (Some(true), Some(false)), "{name}");
        // Garbage: another number, or a string, is absent
        assert_eq!(get(&read(&store(&[(name, Stored::Number(2))]))), None, "{name}");
        assert_eq!(get(&read(&store(&[(name, text("1"))]))), None, "{name}");
    }
}

#[test]
fn choices_are_the_protocols_names() {
    let all = read(&store(&[
        ("keys", text("macOS")),
        ("punctuation", text("western")),
        ("learning", text("nothing")),
        ("model", text("zenz")),
        ("henkanKeys", text("switchMode")),
    ]));
    assert_eq!(all.keys, Some(KeyStyle::MacOs));
    assert_eq!(all.punctuation, Some(Punctuation::Western));
    assert_eq!(all.learning, Some(Learning::Nothing));
    assert_eq!(all.model, Some(Model::Zenz));
    assert_eq!(all.henkan_keys, Some(HenkanKeys::SwitchMode));
    for (name, value) in [("japanese", Punctuation::Japanese), ("commaKuten", Punctuation::CommaKuten), ("toutenPeriod", Punctuation::ToutenPeriod)] {
        assert_eq!(read(&store(&[("punctuation", text(name))])).punctuation, Some(value));
    }
    assert_eq!(read(&store(&[("keys", text("msIME"))])).keys, Some(KeyStyle::MsIme));
    assert_eq!(read(&store(&[("learning", text("onlyOutput"))])).learning, Some(Learning::OnlyOutput));
    assert_eq!(read(&store(&[("learning", text("inputAndOutput"))])).learning, Some(Learning::InputAndOutput));
    assert_eq!(read(&store(&[("model", text("genmai"))])).model, Some(Model::Genmai));
    assert_eq!(read(&store(&[("henkanKeys", text("convert"))])).henkan_keys, Some(HenkanKeys::Convert));
}

#[test]
fn garbage_choices_are_absent() {
    for name in ["keys", "punctuation", "learning", "model", "henkanKeys"] {
        for garbage in [text(""), text("Western"), text("switch mode"), text("\"western\""), Stored::Number(1)] {
            assert!(is_empty(&read(&store(&[(name, garbage.clone())]))), "{name} {garbage:?}");
        }
    }
    // Names the store does not know are not read
    assert!(is_empty(&read(&store(&[("KeyLog", text("C:\\log.txt")), ("henkan", text("switchMode"))]))));
}

#[test]
fn written_and_read_back_the_same() {
    let full = Settings {
        live_conversion: Some(false),
        keys: Some(KeyStyle::MacOs),
        half_width_space: Some(false),
        half_width_symbols: Some(true),
        punctuation: Some(Punctuation::ToutenPeriod),
        learning: Some(Learning::OnlyOutput),
        model: Some(Model::Zenz),
        henkan_keys: Some(HenkanKeys::SwitchMode),
    };
    let written = values(&full);
    assert_eq!(written.iter().map(|(name, _)| *name).collect::<Vec<_>>(), NAMES);
    let kept: HashMap<String, Stored> = written.into_iter().filter_map(|(name, value)| value.map(|value| (name.to_string(), value))).collect();
    assert_eq!(kept.get("liveConversion"), Some(&Stored::Number(0)));
    assert_eq!(kept.get("henkanKeys"), Some(&text("switchMode")));
    assert_eq!(read(&kept), full);
    // Absent settings remove their values
    assert!(values(&Settings::default()).iter().all(|(_, value)| value.is_none()));
}

#[test]
fn absent_settings_shown_as_the_server_has_them() {
    assert_eq!(in_effect(&Settings::default()), SERVER_DEFAULTS);
    let some = Settings { punctuation: Some(Punctuation::Western), ..Settings::default() };
    let shown = in_effect(&some);
    assert_eq!(shown.punctuation, Some(Punctuation::Western));
    assert_eq!(shown.half_width_space, Some(false));
    assert_eq!(shown.henkan_keys, Some(HenkanKeys::Convert));
    // Every setting has a default
    assert!(values(&SERVER_DEFAULTS).iter().all(|(_, value)| value.is_some()));
}
