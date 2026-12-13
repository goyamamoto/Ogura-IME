//! A key tested before it is pressed: TSF may call a key sink's `OnTestKeyDown` and then `OnKeyDown` for the same
//! press. The text service sends the key to the server in the test (the answer says whether the key is taken) and keeps
//! the answer for the key-down that follows, so that the server gets each press once. Hosts that do not test (Notepad)
//! call `OnKeyDown` alone, which then sends the key.
//!
//! A kept answer is used at most once: the key-down takes it and it is gone, whichever key comes. The press is told by
//! the `wParam` (the virtual-key code) and the `lParam` without its repeat count (bits 0–15): an app that types through
//! the IMM32 layer (a plain edit control) gives the test a count of 1 and the key-down a count of 0, and with the whole
//! `lParam` compared each key was sent twice. A key held down repeats as a new test and key-down, whose `lParam` has the
//! previous-state bit (30) set: each is its own press.

/// The answer kept from a test, for the key-down of the same press
#[derive(Debug)]
pub struct Presses<T> {
    tested: Option<(usize, isize, T)>,
}

impl<T> Default for Presses<T> {
    fn default() -> Self {
        Self { tested: None }
    }
}

impl<T> Presses<T> {
    /// After a test that took the key: its answer, for the key-down. An earlier answer not taken is dropped
    pub fn keep(&mut self, wparam: usize, lparam: isize, answer: T) {
        self.tested = Some((wparam, lparam, answer));
    }

    /// After a test that did not take the key (nothing is kept)
    pub fn forget(&mut self) {
        self.tested = None;
    }

    /// At the key-down: the kept answer when it is for this press, else None (the key is to be sent now). Whatever was
    /// kept is gone after this
    pub fn take(&mut self, wparam: usize, lparam: isize) -> Option<T> {
        let (tested_wparam, tested_lparam, answer) = self.tested.take()?;
        same_press((tested_wparam, tested_lparam), (wparam, lparam)).then_some(answer)
    }
}

/// Whether two key events are the same press: the same `wParam`, and the same `lParam` but for its repeat count
pub fn same_press(a: (usize, isize), b: (usize, isize)) -> bool {
    a.0 == b.0 && (a.1 as u32) >> 16 == (b.1 as u32) >> 16
}
