//! A log of the keys the text service is given, for finding out what a keyboard sends.
//!
//! Off unless the user's registry names a file: `HKCU\Software\Ogura`, value `KeyLog` (a string, the file's path). Each
//! line is one call of the key sink or one change of the open/close compartment: the virtual-key code, the scan code and
//! flags from the `lParam`, the key the server is sent, and its answer (whether it was taken, the mode, and the lengths
//! of the text: not the text itself). The path is read once per process, when the text
//! service is first activated in it.

use std::fs::{File, OpenOptions};
use std::io::Write;
use std::sync::{Mutex, OnceLock};

use windows::core::w;
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_SZ};
use windows::Win32::System::SystemInformation::GetTickCount64;
use windows::Win32::System::Threading::{GetCurrentProcessId, GetCurrentThreadId};

static LOG: OnceLock<Option<Mutex<File>>> = OnceLock::new();

fn path() -> Option<String> {
    let mut buffer = vec![0u16; 1024];
    let mut size = (buffer.len() * 2) as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!("Software\\Ogura"),
            w!("KeyLog"),
            RRF_RT_REG_SZ,
            None,
            Some(buffer.as_mut_ptr().cast()),
            Some(&mut size),
        )
    };
    if status.is_err() {
        return None;
    }
    let length = (size as usize / 2).saturating_sub(1).min(buffer.len());
    let path = String::from_utf16_lossy(&buffer[..length]);
    (!path.is_empty()).then_some(path)
}

fn log() -> Option<&'static Mutex<File>> {
    LOG.get_or_init(|| path().and_then(|path| OpenOptions::new().create(true).append(true).open(path).ok()).map(Mutex::new))
        .as_ref()
}

/// Writes a line, with the time (GetTickCount64), the process and the thread before it
pub fn line(text: impl FnOnce() -> String) {
    let Some(file) = log() else {
        return;
    };
    let line = format!("{} {} {} {}\r\n", unsafe { GetTickCount64() }, unsafe { GetCurrentProcessId() }, unsafe { GetCurrentThreadId() }, text());
    if let Ok(mut file) = file.lock() {
        let _ = file.write_all(line.as_bytes());
    }
}

/// A key event's `wParam` and `lParam` as a log shows them
pub fn key(wparam: usize, lparam: isize) -> String {
    let flags = lparam as u32;
    format!(
        "vk=0x{:02X} scan=0x{:02X} ext={} alt={} up={} repeat={} lparam=0x{:08X}",
        wparam & 0xFFFF,
        (flags >> 16) & 0xFF,
        u8::from(flags & (1 << 24) != 0),
        u8::from(flags & (1 << 29) != 0),
        u8::from(flags & (1 << 31) != 0),
        u8::from(flags & (1 << 30) != 0),
        flags
    )
}
