//! Messages as they really are on the wire between the Linux front ends and the Swift server.
//!
//! Replies: printed by Swift's `JSONEncoder` from the types of `Linux/server/Sources/OguraEngine/Protocol.swift` (copied
//! unchanged into a small program, with the values that `Input.swift` and `Server.swift` put in them). Swift writes the
//! fields in no fixed order and escapes `/` as `\/`; both are kept as printed.
//!
//! Requests: as the C++ front ends build them with nlohmann::json, which writes the fields in alphabetical order without
//! spaces (`Linux/common/connection.cpp`, `Linux/fcitx5/src/engine.cpp`, `Linux/fcitx5/src/config.h`,
//! `Linux/ibus/src/engine.cpp`). The id is added by `Connection::request` (connection.cpp:207).

use ogura_protocol::*;

fn reply(json: &str) -> Reply {
    serde_json::from_str(json).unwrap_or_else(|error| panic!("{json}: {error}"))
}

fn request(json: &str) -> Request {
    serde_json::from_str(json).unwrap_or_else(|error| panic!("{json}: {error}"))
}

/// Read, written again and read once more, it is the same
fn round_trip_reply(json: &str) -> Reply {
    let first = reply(json);
    let again: Reply = serde_json::from_str(&serde_json::to_string(&first).unwrap()).unwrap();
    assert_eq!(first, again, "{json}");
    first
}

fn round_trip_request(json: &str) -> Request {
    let first = request(json);
    let again: Request = serde_json::from_str(&serde_json::to_string(&first).unwrap()).unwrap();
    assert_eq!(first, again, "{json}");
    first
}

// MARK: - Replies (Swift JSONEncoder)

#[test]
fn hello_answer() {
    // Server.swift:246 `reply = Reply()`, then the id (:264)
    let answer = round_trip_reply(r#"{"id":1}"#);
    assert_eq!(answer, Reply { id: Some(1), ..Reply::default() });
    assert!(!answer.is_update());
}

#[test]
fn key_while_typing() {
    // Input.swift:162 `Reply(handled:commits:view:)` with the context set by Server.swift:265
    let answer = round_trip_reply(
        r#"{"handled":true,"view":{"candidates":[],"preedit":[{"text":"あ","style":"plain"}],"cursor":1,"numbered":false,"pageSize":9,"mode":"japanese"},"context":"one","id":2}"#,
    );
    assert_eq!(answer.handled, Some(true));
    assert_eq!(answer.context.as_deref(), Some("one"));
    assert_eq!(answer.commits, None);
    let view = answer.view.unwrap();
    assert_eq!(view.text(), "あ");
    assert_eq!(view.cursor, 1);
    assert_eq!(view.page_size, 9);
    assert_eq!(view.mode, Mode::Japanese);
    assert_eq!(view.selected, None);
}

#[test]
fn key_selecting_a_candidate() {
    // Input.swift:137-152: clauses with their styles, numbered candidates, one selected; a note only where there is one
    let answer = round_trip_reply(
        r#"{"context":"one","id":7,"handled":true,"view":{"pageSize":9,"cursor":0,"preedit":[{"style":"focused","text":"熱い"},{"style":"unfocused","text":"本を読む"}],"numbered":true,"mode":"japanese","selected":1,"candidates":[{"text":"熱い"},{"text":"厚い","note":"厚みがある"},{"text":"1\/2"}]}}"#,
    );
    let view = answer.view.unwrap();
    assert_eq!(view.preedit[0], Part { text: "熱い".into(), style: Style::Focused });
    assert_eq!(view.preedit[1].style, Style::Unfocused);
    assert!(view.numbered);
    assert_eq!(view.selected, Some(1));
    assert_eq!(view.candidates[0].note, None);
    assert_eq!(view.candidates[1].note.as_deref(), Some("厚みがある"));
    assert_eq!(view.candidates[2].text, "1/2", "Swift's escaped slash");
}

#[test]
fn enter_commits() {
    // ServerTests.swift:224-227: Enter commits what is typed and nothing is shown after it
    let answer = round_trip_reply(
        r#"{"commits":["あ"],"view":{"numbered":false,"mode":"japanese","pageSize":9,"candidates":[],"preedit":[],"cursor":0},"context":"one","id":3,"handled":true}"#,
    );
    assert_eq!(answer.commits, Some(vec!["あ".to_string()]));
    assert!(answer.view.unwrap().preedit.is_empty());
}

#[test]
fn key_passed_to_the_app() {
    // ServerTests.swift:269-270: in Latin mode a letter may be the app's
    let answer = round_trip_reply(
        r#"{"view":{"numbered":false,"mode":"latin","pageSize":9,"candidates":[],"preedit":[],"cursor":0},"context":"x","id":4,"handled":false}"#,
    );
    assert_eq!(answer.handled, Some(false));
    assert_eq!(answer.view.unwrap().mode, Mode::Latin);
}

#[test]
fn update_of_the_servers_own() {
    // Input.swift:224-228 `sendUpdate`: no id, the context set by Server.swift:294
    let update = round_trip_reply(
        r#"{"context":"x","view":{"numbered":false,"mode":"japanese","pageSize":9,"candidates":[],"preedit":[{"text":"今日はGitHubにpushした","style":"plain"}],"cursor":17}}"#,
    );
    assert!(update.is_update());
    assert_eq!(update.view.unwrap().text(), "今日はGitHubにpushした");
}

#[test]
fn errors() {
    // Server.swift:231, :235, :242, :259, :273
    let unreadable = round_trip_reply(r#"{"error":"the request cannot be read"}"#);
    assert_eq!(unreadable.id, None);
    assert!(!unreadable.is_update(), "an error without an id is not an update");
    assert_eq!(round_trip_reply(r#"{"error":"hello comes first","id":1}"#).error.as_deref(), Some("hello comes first"));
    assert_eq!(round_trip_reply(r#"{"error":"version 1 is spoken here","id":1}"#).id, Some(1));
    assert_eq!(round_trip_reply(r#"{"error":"no context","id":5}"#).error.as_deref(), Some("no context"));
    let no_key = round_trip_reply(r#"{"error":"no key","context":"x","id":6,"handled":false}"#);
    assert_eq!(no_key.handled, Some(false));
}

#[test]
fn unknown_fields_are_ignored() {
    // As Swift's JSONDecoder does: a later server may say more
    let answer = reply(r#"{"id":9,"handled":true,"later":{"anything":[1,2]}}"#);
    assert_eq!(answer.id, Some(9));
}

// MARK: - Requests (C++ front ends)

#[test]
fn hello_request() {
    // connection.cpp:88 `{{"kind", "hello"}, {"version", kProtocolVersion}}`
    let hello = round_trip_request(r#"{"id":1,"kind":"hello","version":1}"#);
    assert_eq!(hello, Request::hello(1));
}

#[test]
fn key_request() {
    // fcitx5/src/engine.cpp:242-252 and :224 (context: the input context's UUID in hex, engine.cpp:64-68)
    let key = round_trip_request(
        r#"{"context":"0123456789abcdef0123456789abcdef","id":3,"key":{"isRepeat":false,"modifiers":0,"symbol":97,"time":1234.5678},"kind":"key","surrounding":{"left":"前の文。","right":"後ろの文"}}"#,
    );
    assert_eq!(key.kind, Kind::Key);
    assert_eq!(key.key, Some(Key { symbol: 0x61, modifiers: 0, is_repeat: false, time: Some(1234.5678) }));
    assert_eq!(key.surrounding, Some(Surrounding { left: "前の文。".into(), right: "後ろの文".into() }));
    // ibus/src/engine.cpp:89-91: Ctrl+U, held down, no surrounding text
    let held = round_trip_request(r#"{"context":"7","id":4,"key":{"isRepeat":true,"modifiers":4,"symbol":117,"time":99.25},"kind":"key"}"#);
    let held_key = held.key.unwrap();
    assert_eq!(held_key.modifiers, modifier::CONTROL);
    assert!(held_key.is_repeat);
    assert_eq!(held.surrounding, None);
}

#[test]
fn settings_request() {
    // fcitx5/src/config.h:36-44, with the defaults of config.h:22-28
    let settings = round_trip_request(
        r#"{"id":2,"kind":"settings","settings":{"halfWidthSpace":true,"halfWidthSymbols":true,"keys":"msIME","learning":"inputAndOutput","liveConversion":true,"model":"genmai","punctuation":"japanese"}}"#,
    );
    let expected = Settings {
        live_conversion: Some(true),
        keys: Some(KeyStyle::MsIme),
        half_width_space: Some(true),
        half_width_symbols: Some(true),
        punctuation: Some(Punctuation::Japanese),
        learning: Some(Learning::InputAndOutput),
        model: Some(Model::Genmai),
        henkan_keys: None,
    };
    assert_eq!(settings, Request::settings(2, expected));
    // Every other value each enum has in config.h:32-35
    let others = request(
        r#"{"id":3,"kind":"settings","settings":{"keys":"macOS","learning":"onlyOutput","model":"zenz","punctuation":"commaKuten"}}"#,
    );
    let others = others.settings.unwrap();
    assert_eq!(others.keys, Some(KeyStyle::MacOs));
    assert_eq!(others.learning, Some(Learning::OnlyOutput));
    assert_eq!(others.model, Some(Model::Zenz));
    assert_eq!(others.live_conversion, None, "what is missing stays as it is");
    for (name, value) in [("toutenPeriod", Punctuation::ToutenPeriod), ("western", Punctuation::Western)] {
        let one = request(&format!(r#"{{"id":4,"kind":"settings","settings":{{"punctuation":"{name}"}}}}"#));
        assert_eq!(one.settings.unwrap().punctuation, Some(value));
    }
    assert_eq!(request(r#"{"id":5,"kind":"settings","settings":{"learning":"nothing"}}"#).settings.unwrap().learning, Some(Learning::Nothing));
    // Protocol.swift's HenkanKeys, which no Linux front end sends
    for (name, value) in [("convert", HenkanKeys::Convert), ("switchMode", HenkanKeys::SwitchMode)] {
        let json = format!(r#"{{"id":6,"kind":"settings","settings":{{"henkanKeys":"{name}"}}}}"#);
        assert_eq!(round_trip_request(&json).settings.unwrap().henkan_keys, Some(value));
    }
}

#[test]
fn other_requests() {
    // fcitx5/src/engine.cpp:280 commit, :291 pick, :215 close; ibus/src/engine.cpp:182 mode
    assert_eq!(round_trip_request(r#"{"context":"ab","id":5,"kind":"commit"}"#), Request::new(5, Kind::Commit, Some("ab".into())));
    assert_eq!(round_trip_request(r#"{"context":"ab","id":6,"kind":"pick","row":2}"#), Request::pick(6, "ab", 2));
    assert_eq!(round_trip_request(r#"{"context":"ab","id":7,"kind":"close"}"#), Request::new(7, Kind::Close, Some("ab".into())));
    assert_eq!(round_trip_request(r#"{"context":"ab","id":8,"kind":"mode","mode":"latin"}"#), Request::mode(8, "ab", Mode::Latin));
    // Protocol.swift:15-31: the kinds no Linux front end sends today, by their Swift names
    assert_eq!(request(r#"{"context":"ab","id":9,"kind":"focusIn"}"#).kind, Kind::FocusIn);
    assert_eq!(request(r#"{"context":"ab","id":10,"kind":"focusOut"}"#).kind, Kind::FocusOut);
}

#[test]
fn requests_written_here_leave_out_what_is_missing() {
    // Swift reads an absent optional as nil, as the C++ front ends rely on
    assert_eq!(serde_json::to_string(&Request::hello(1)).unwrap(), r#"{"id":1,"kind":"hello","version":1}"#);
    let key = Request::key(2, "doc-1", Key { symbol: 0xFF0D, modifiers: 0, is_repeat: false, time: None }, None);
    assert_eq!(
        serde_json::to_string(&key).unwrap(),
        r#"{"id":2,"kind":"key","context":"doc-1","key":{"symbol":65293,"modifiers":0,"isRepeat":false}}"#
    );
}

#[test]
fn a_key_without_is_repeat_is_refused_as_swift_refuses_it() {
    // LinuxKey.isRepeat is not optional (KeyTranslation.swift:8): Swift's decoder needs it, and so does this one
    assert!(serde_json::from_str::<Key>(r#"{"symbol":97,"modifiers":0}"#).is_err());
}

// MARK: - Framing (MessageFramingTests.swift)

#[test]
fn frames_are_taken_apart_however_the_bytes_arrive() {
    // MessageFramingTests.swift:8-21
    let messages: Vec<Vec<u8>> = vec![br#"{"id":1}"#.to_vec(), Vec::new(), "あ".repeat(1000).into_bytes()];
    let bytes: Vec<u8> = messages.iter().flat_map(|message| frame(message)).collect();
    for size in [1, 3, 7, 4096] {
        let mut reader = MessageReader::new();
        let mut taken = Vec::new();
        for chunk in bytes.chunks(size) {
            reader.append(chunk);
            while let Some(message) = reader.next_message().unwrap() {
                taken.push(message);
            }
        }
        assert_eq!(taken, messages, "pieces of {size}");
        assert!(!reader.has_partial());
    }
}

#[test]
fn a_long_message_is_refused_unread() {
    // MessageFramingTests.swift:24-31
    let mut reader = MessageReader::new();
    reader.append(&[0xFF, 0xFF, 0xFF, 0x7F]);
    assert!(matches!(reader.next_message(), Err(FrameError::TooLong(_))));
    let mut bytes: &[u8] = &[0xFF, 0xFF, 0xFF, 0x7F];
    assert!(matches!(read_message::<_, Reply>(&mut bytes), Err(FrameError::TooLong(_))));
}

#[test]
fn the_length_is_little_endian() {
    // MessageFraming.swift:21 and :34; connection.cpp:128-130
    assert_eq!(frame(br#"{"id":1}"#)[..4], [8, 0, 0, 0]);
    assert_eq!(frame(&vec![b' '; 0x01_0203])[..4], [0x03, 0x02, 0x01, 0x00]);
}

#[test]
fn messages_written_and_read_over_a_stream() {
    let mut wire = Vec::new();
    write_message(&mut wire, &Request::hello(1)).unwrap();
    write_message(&mut wire, &Request::mode(2, "x", Mode::Japanese)).unwrap();
    let mut stream: &[u8] = &wire;
    assert_eq!(read_message::<_, Request>(&mut stream).unwrap(), Some(Request::hello(1)));
    assert_eq!(read_message::<_, Request>(&mut stream).unwrap(), Some(Request::mode(2, "x", Mode::Japanese)));
    assert_eq!(read_message::<_, Request>(&mut stream).unwrap(), None, "ended between messages");
    let mut cut: &[u8] = &wire[..wire.len() - 1];
    let _ = read_message::<_, Request>(&mut cut).unwrap();
    assert!(matches!(read_message::<_, Request>(&mut cut), Err(FrameError::Truncated)));
}
