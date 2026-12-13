//! The Win32 calls that fill a buffer of ours, declared here with a mutable pointer.
//!
//! The windows crate (0.62) hands Windows such a buffer as a pointer made from a shared borrow (`as_ptr`, transmuted).
//! Writing through it is undefined behaviour, and the compiler acts on it: in the release build `GetKeyboardState`'s
//! array read back as the zeros it started with, so no modifier was ever seen held (Ctrl+A reached the server as a plain
//! a, capitals came without Shift). Every call of this kind goes through here.

use std::ffi::c_void;

use windows::core::BOOL;
use windows::Win32::Foundation::{HANDLE, HMODULE};
use windows::Win32::System::IO::OVERLAPPED;
use windows::Win32::UI::Input::KeyboardAndMouse::HKL;

#[link(name = "user32")]
extern "system" {
    fn GetKeyboardState(state: *mut u8) -> BOOL;
    fn ToUnicodeEx(key: u32, scan: u32, state: *const u8, text: *mut u16, length: i32, flags: u32, layout: HKL) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    #[link_name = "ReadFile"]
    fn ReadFileRaw(file: HANDLE, buffer: *mut c_void, length: u32, read: *mut u32, overlapped: *mut OVERLAPPED) -> BOOL;
    #[link_name = "GetModuleFileNameW"]
    fn GetModuleFileNameRaw(module: HMODULE, name: *mut u16, length: u32) -> u32;
}

/// The state of each key for this thread, as of the key event being handled
pub fn keyboard_state() -> [u8; 256] {
    let mut state = [0u8; 256];
    // On failure all keys read as up
    let _ = unsafe { GetKeyboardState(state.as_mut_ptr()) };
    state
}

/// What the key makes on the layout with the given key state, into `text`: the count of UTF-16 units (negative: a dead
/// key)
pub fn to_unicode(key: u32, scan: u32, state: &[u8; 256], text: &mut [u16], flags: u32, layout: HKL) -> i32 {
    unsafe { ToUnicodeEx(key, scan, state.as_ptr(), text.as_mut_ptr(), text.len() as i32, flags, layout) }
}

/// Starts an overlapped read into `buffer`, which must stay put until the read ends (`OVERLAPPED`'s event)
///
/// # Safety
/// `overlapped` is valid until the read ends, and so is `buffer`
pub unsafe fn read_file(file: HANDLE, buffer: &mut [u8], overlapped: *mut OVERLAPPED) -> windows::core::Result<()> {
    ReadFileRaw(file, buffer.as_mut_ptr().cast(), buffer.len() as u32, std::ptr::null_mut(), overlapped).ok()
}

/// The module's path into `name`: the count of UTF-16 units written (as GetModuleFileNameW)
pub fn module_file_name(module: HMODULE, name: &mut [u16]) -> u32 {
    unsafe { GetModuleFileNameRaw(module, name.as_mut_ptr(), name.len() as u32) }
}
