//! A text service's key sink as `ogura-tsf` runs it, with the server replaced by a list of the keys sent: a test sends
//! the key and keeps the answer when the key is taken; a key-down uses the kept answer for the same press, or sends

use ogura_keys::presses::{same_press, Presses};

#[derive(Default)]
struct Sink {
    presses: Presses<u16>,
    sent: Vec<u16>,
    shown: Vec<u16>,
}

impl Sink {
    fn test(&mut self, vk: u16, lparam: u32) {
        self.sent.push(vk);
        self.presses.keep(usize::from(vk), lparam as i32 as isize, vk);
    }

    fn down(&mut self, vk: u16, lparam: u32) {
        let answer = match self.presses.take(usize::from(vk), lparam as i32 as isize) {
            Some(answer) => answer,
            None => {
                self.sent.push(vk);
                vk
            }
        };
        self.shown.push(answer);
    }
}

const K: u16 = 0x4B;
const A: u16 = 0x41;

#[test]
fn a_tested_key_is_sent_once() {
    // As logged in an x64 edit control: the test with a repeat count of 1, the key-down with 0
    let mut sink = Sink::default();
    sink.test(K, 0x0025_0001);
    sink.down(K, 0x0025_0000);
    assert_eq!(sink.sent, [K]);
    assert_eq!(sink.shown, [K]);
}

#[test]
fn a_key_not_tested_is_sent_at_the_key_down() {
    // Notepad's way: OnKeyDown alone
    let mut sink = Sink::default();
    sink.down(K, 0x0025_0001);
    sink.down(A, 0x001E_0001);
    assert_eq!(sink.sent, [K, A]);
}

#[test]
fn a_kept_answer_is_used_once() {
    // A key held down: the first press, then a repeat (previous-state bit set), each tested and pressed
    let mut sink = Sink::default();
    sink.test(K, 0x0025_0001);
    sink.down(K, 0x0025_0000);
    sink.test(K, 0x4025_0001);
    sink.down(K, 0x4025_0000);
    assert_eq!(sink.sent, [K, K]);
    // The same key pressed twice with the very same lParams: still two presses, two sends
    let mut sink = Sink::default();
    for _ in 0..2 {
        sink.test(K, 0x0025_0001);
        sink.down(K, 0x0025_0001);
    }
    assert_eq!(sink.sent, [K, K]);
    // A key-down after the kept answer was taken sends again
    let mut sink = Sink::default();
    sink.test(K, 0x0025_0001);
    sink.down(K, 0x0025_0000);
    sink.down(K, 0x0025_0000);
    assert_eq!(sink.sent, [K, K]);
}

#[test]
fn a_key_down_of_another_key_is_sent_and_the_tested_answer_dropped() {
    // A test of one key and a key-down of another: the other key is sent; the tested key's answer is not shown (the
    // server has had that key: it is one key ahead of the app)
    let mut sink = Sink::default();
    sink.test(K, 0x0025_0001);
    sink.down(A, 0x001E_0000);
    assert_eq!(sink.sent, [K, A]);
    assert_eq!(sink.shown, [A]);
    // and nothing is left kept
    sink.down(K, 0x0025_0000);
    assert_eq!(sink.sent, [K, A, K]);
}

#[test]
fn the_press_is_the_lparam_without_the_repeat_count() {
    assert!(same_press((0x4B, 0x0025_0001), (0x4B, 0x0025_0000)));
    assert!(!same_press((0x4B, 0x0025_0001), (0x41, 0x0025_0001)));
    assert!(!same_press((0x4B, 0x0025_0001), (0x4B, 0x0026_0001)));
    assert!(!same_press((0x4B, 0x0025_0001), (0x4B, 0x4025_0001)));
    assert!(!same_press((0x4B, 0x0025_0001), (0x4B, 0xC025_0001u32 as i32 as isize)));
    assert!(!same_press((0x4B, 0x0025_0001), (0x4B, 0x0125_0001)));
}
