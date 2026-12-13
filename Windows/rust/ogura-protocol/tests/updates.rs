//! The updates kept until they can be shown: what is left equals what showing each in order would leave

use ogura_protocol::*;

fn view(text: &str) -> View {
    View {
        preedit: vec![Part { text: text.into(), style: Style::Plain }],
        cursor: text.chars().count() as i64,
        candidates: vec![],
        selected: None,
        numbered: false,
        page_size: 9,
        mode: Mode::Japanese,
    }
}

fn update(context: &str, commits: &[&str], shown: Option<&str>) -> Reply {
    Reply {
        context: Some(context.into()),
        commits: (!commits.is_empty()).then(|| commits.iter().map(|text| text.to_string()).collect()),
        view: shown.map(view),
        ..Reply::default()
    }
}

fn answer(id: i64, context: &str, commits: &[&str], shown: Option<&str>) -> Reply {
    Reply { id: Some(id), handled: Some(true), ..update(context, commits, shown) }
}

#[test]
fn the_last_view_is_kept_and_every_commit_in_order() {
    let mut updates = Updates::default();
    assert!(updates.push(update("a", &["今日"], Some("は"))));
    assert!(updates.push(update("a", &[], Some("わ"))));
    assert!(updates.push(update("a", &["は"], Some("天気"))));
    let pending = updates.take("a").unwrap();
    assert_eq!(pending.commits, ["今日", "は"]);
    assert_eq!(pending.view, Some(view("天気")));
    assert!(updates.is_empty());
}

#[test]
fn an_update_without_a_view_keeps_the_view_before_it() {
    let mut updates = Updates::default();
    updates.push(update("a", &[], Some("きょう")));
    updates.push(update("a", &["x"], None));
    let pending = updates.take("a").unwrap();
    assert_eq!(pending.commits, ["x"]);
    assert_eq!(pending.view, Some(view("きょう")));
}

#[test]
fn inputs_are_kept_apart() {
    let mut updates = Updates::default();
    updates.push(update("a", &[], Some("あ")));
    updates.push(update("b", &[], Some("い")));
    assert_eq!(updates.inputs().collect::<Vec<_>>(), ["a", "b"]);
    assert_eq!(updates.take("b").unwrap().view, Some(view("い")));
    assert_eq!(updates.take("a").unwrap().view, Some(view("あ")));
    assert!(updates.take("a").is_none());
}

#[test]
fn answers_errors_and_updates_without_an_input_are_not_kept() {
    let mut updates = Updates::default();
    assert!(!updates.push(answer(3, "a", &[], Some("あ"))));
    assert!(!updates.push(Reply { error: Some("no".into()), ..update("a", &[], None) }));
    assert!(!updates.push(Reply { context: None, ..update("a", &[], Some("あ")) }));
    assert!(updates.is_empty());
}

#[test]
fn an_answer_takes_the_commits_before_it_and_drops_the_older_view() {
    let mut updates = Updates::default();
    updates.push(update("a", &["今日は"], Some("てんき")));
    let mut reply = answer(4, "a", &["天気"], Some("が"));
    updates.absorb(&mut reply);
    assert_eq!(reply.commits, Some(vec!["今日は".to_string(), "天気".to_string()]));
    assert_eq!(reply.view, Some(view("が")));
    assert!(updates.is_empty());
}

#[test]
fn an_answer_without_commits_gets_those_of_the_updates() {
    let mut updates = Updates::default();
    updates.push(update("a", &["今日は"], Some("てんき")));
    let mut reply = answer(4, "a", &[], Some("てんきが"));
    updates.absorb(&mut reply);
    assert_eq!(reply.commits, Some(vec!["今日は".to_string()]));
    assert!(updates.is_empty());
}

#[test]
fn an_answer_without_a_view_leaves_the_view_of_the_updates() {
    let mut updates = Updates::default();
    updates.push(update("a", &["x"], Some("あ")));
    let mut reply = answer(5, "a", &[], None);
    updates.absorb(&mut reply);
    assert_eq!(reply.commits, Some(vec!["x".to_string()]));
    let pending = updates.take("a").unwrap();
    assert!(pending.commits.is_empty());
    assert_eq!(pending.view, Some(view("あ")));
}

#[test]
fn an_answer_for_another_input_leaves_the_updates() {
    let mut updates = Updates::default();
    updates.push(update("a", &[], Some("あ")));
    let mut reply = answer(6, "b", &[], Some("い"));
    updates.absorb(&mut reply);
    assert_eq!(reply.commits, None);
    assert_eq!(updates.take("a").unwrap().view, Some(view("あ")));
}

#[test]
fn pending_as_a_reply_commits_then_shows() {
    let pending = Pending { commits: vec!["今日".into()], view: Some(view("は")) };
    let reply = pending.into_reply("a".into());
    assert_eq!(reply.context.as_deref(), Some("a"));
    assert_eq!(reply.commits, Some(vec!["今日".to_string()]));
    assert_eq!(reply.view, Some(view("は")));
    assert!(reply.id.is_none());
    let empty = Pending::default().into_reply("a".into());
    assert_eq!(empty.commits, None);
}
