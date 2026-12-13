//! A key event as `ogura-keys` takes it: the virtual-key code and flags of the event, the modifiers held now, and the
//! character the keyboard layout makes of it.

use ogura_keys::{Layout, WindowsKey};
use windows::Win32::Foundation::{LPARAM, WPARAM};
use windows::Win32::UI::Input::KeyboardAndMouse::{GetKeyboardLayout, GetKeyboardType};

use crate::ffi;

/// `ToUnicodeEx`: leave the keyboard state as it is (Windows 10 1607 and later)
const DO_NOT_CHANGE_STATE: u32 = 1 << 2;

/// GetKeyboardType(0) of a Japanese keyboard
const JAPANESE_KEYBOARD: i32 = 7;

pub fn read(wparam: WPARAM, lparam: LPARAM) -> WindowsKey {
    let vk = (wparam.0 & 0xFFFF) as u16;
    let flags = lparam.0 as u32;
    let scan = (flags >> 16) & 0xFF;
    let extended = flags & (1 << 24) != 0;
    // The previous key state: down already, so this is the key held
    let is_repeat = flags & (1 << 30) != 0;
    let state = ffi::keyboard_state();
    let down = |code: u16| state[usize::from(code)] & 0x80 != 0;
    let layout = if unsafe { GetKeyboardType(0) } == JAPANESE_KEYBOARD { Layout::Japanese } else { Layout::Us };
    let mut text = [0u16; 8];
    let count = ffi::to_unicode(u32::from(vk), scan, &state, &mut text, DO_NOT_CHANGE_STATE, unsafe { GetKeyboardLayout(0) });
    let character = if count == 1 { char::from_u32(u32::from(text[0])) } else { None };
    WindowsKey {
        vk,
        extended,
        shift: down(ogura_keys::vk::SHIFT),
        control: down(ogura_keys::vk::CONTROL),
        alt: down(ogura_keys::vk::MENU),
        win: down(ogura_keys::vk::LWIN) || down(ogura_keys::vk::RWIN),
        caps_lock: state[usize::from(ogura_keys::vk::CAPITAL)] & 1 != 0,
        character,
        layout,
        is_repeat,
        // The server's clock on Windows is not known yet (Windows/docs/development.md): no time is sent
        time: None,
    }
}
