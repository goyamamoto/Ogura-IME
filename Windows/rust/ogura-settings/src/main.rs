//! Ogura's settings window (ogura-settings.exe): the settings the server takes, shown as Windows shows a dialog's,
//! kept in the store (`ogura_store`), and told to a running server at once. The text service starts it (a right click
//! on あ/A in the taskbar, or 設定… in the menu of the floating language bar); the text service also tells the store
//! to every server it connects to, so a server started later has the settings too.

#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
mod window;

#[cfg(windows)]
fn main() {
    window::run();
}

/// Windows only
#[cfg(not(windows))]
fn main() {}
