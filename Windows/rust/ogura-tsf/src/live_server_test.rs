//! The text service's connection with the real conversion server, on the pipe it opens (`pipe::default_name`): hello,
//! then a sentence typed key by key as the Linux install check types it, and Enter. Ignored by default: it needs a server
//! running as this user with the models (Ogura's `Linux/server`, built for Windows). Run it with
//! `cargo test -p ogura-tsf live_server -- --ignored --nocapture`.
//!
//! `live_server_text_after_each_key` types what `OGURA_LIVE_KEYS` holds (letters, capitals with Shift), waiting
//! `OGURA_LIVE_PAUSE_MS` (2000 by default) after each key, and prints for each key the text of its answer and of the last
//! update that came before the next key: what the text service shows after it. For telling what the server sent from
//! what the text service showed.

use std::time::{Duration, Instant};

use ogura_protocol::{modifier, Key, Reply, Request};

use crate::connection::Connection;

/// Enter, as the X11 key symbol the server takes (`XK_Return`)
const ENTER: u32 = 0xFF0D;

/// The text the replies commit, in order
fn commits(replies: &[Reply]) -> String {
    replies.iter().filter_map(|reply| reply.commits.as_ref()).flatten().cloned().collect()
}

#[test]
#[ignore = "needs a running server with the models"]
fn live_server_converts_a_typed_sentence() {
    let mut connection = Connection::default();
    assert!(connection.ensure(), "no server answered hello on {:?}", crate::pipe::default_name());
    let context = "live-server-test";
    let mut replies = Vec::new();
    for symbol in "kyouhagithubnipushsita.".chars().map(u32::from).chain([ENTER]) {
        let key = Key { symbol, modifiers: 0, is_repeat: false, time: None };
        let reply = connection.request(|id| Request::key(id, context, key, None)).expect("the server answers each key");
        assert!(reply.error.is_none(), "error: {:?}", reply.error);
        assert_eq!(reply.handled, Some(true), "key {symbol:#x} was not the input method's");
        replies.push(reply);
    }
    // The updates after the last answer (the answers took in the commits of those before them)
    if let Some(pending) = connection.shared().updates().take(context) {
        replies.push(pending.into_reply(context.into()));
    }
    let committed = commits(&replies);
    println!("committed: {committed}");
    assert_eq!(committed, "今日はGitHubにpushした。");
    let last = replies.last().and_then(|reply| reply.view.as_ref()).expect("Enter's reply has a view");
    assert!(last.preedit.is_empty(), "nothing is shown after Enter");
}

#[test]
#[ignore = "needs a running server with the models, and OGURA_LIVE_KEYS"]
fn live_server_text_after_each_key() {
    let Ok(keys) = std::env::var("OGURA_LIVE_KEYS") else {
        println!("OGURA_LIVE_KEYS is not set: nothing typed");
        return;
    };
    let pause = std::env::var("OGURA_LIVE_PAUSE_MS").ok().and_then(|ms| ms.parse().ok()).unwrap_or(2000);
    let mut connection = Connection::default();
    assert!(connection.ensure(), "no server answered hello on {:?}", crate::pipe::default_name());
    let context = "live-server-each-key";
    let text = |reply: &Reply| reply.view.as_ref().map(|view| view.text()).unwrap_or_default();
    // The keys, then Enter (None)
    for (index, character) in keys.chars().map(Some).chain([None]).enumerate() {
        let (symbol, modifiers) = match character {
            None => (ENTER, 0),
            Some(letter) if letter.is_ascii_uppercase() => (u32::from(letter), modifier::SHIFT),
            Some(other) => (u32::from(other), 0),
        };
        let key = Key { symbol, modifiers, is_repeat: false, time: None };
        let reply = connection.request(|id| Request::key(id, context, key, None)).expect("the server answers each key");
        let answered = text(&reply);
        let mut updates = 0;
        let mut last = None;
        let until = Instant::now() + Duration::from_millis(pause);
        while Instant::now() < until {
            std::thread::sleep(Duration::from_millis(10));
            if let Some(pending) = connection.shared().updates().take(context) {
                updates += 1;
                if pending.view.is_some() {
                    last = Some(pending.into_reply(context.into()));
                }
            }
        }
        let shown = last.as_ref().map(text).unwrap_or_else(|| answered.clone());
        println!("{}\t{}\t{}\t{}\t{}", index + 1, answered, updates, shown, reply.commits.unwrap_or_default().concat());
    }
}
