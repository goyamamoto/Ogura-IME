//! The COM class's registry keys.
//!
//! Adapted from azooKey-Windows crates/client/src/extension.rs and register.rs (MIT, Copyright (c) 2026 fkunn1326).

use windows::core::{Result, HSTRING, PCWSTR};
use windows::Win32::Foundation::{ERROR_FILE_NOT_FOUND, MAX_PATH};
use windows::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegDeleteTreeW, RegSetValueExW, HKEY, HKEY_CLASSES_ROOT, KEY_WRITE,
    REG_OPTION_NON_VOLATILE, REG_SZ,
};

use crate::globals;

/// The full path of this DLL
pub fn module_path() -> Result<String> {
    let mut buffer = vec![0u16; MAX_PATH as usize];
    loop {
        let length = crate::ffi::module_file_name(globals::module(), &mut buffer) as usize;
        if length == 0 {
            return Err(windows::core::Error::from_thread());
        }
        if length < buffer.len() {
            return Ok(String::from_utf16_lossy(&buffer[..length]));
        }
        buffer.resize(buffer.len() * 2, 0);
    }
}

fn class_key() -> String {
    format!("CLSID\\{{{:?}}}", globals::CLSID_TEXT_SERVICE)
}

/// HKCR\CLSID\{class} named Ogura, and its InprocServer32: this DLL, apartment threaded
pub fn register_class(dll_path: &str) -> Result<()> {
    let class = class_key();
    set_string(&class, "", globals::NAME)?;
    let server = format!("{class}\\InprocServer32");
    set_string(&server, "", dll_path)?;
    set_string(&server, "ThreadingModel", "Apartment")
}

pub fn unregister_class() -> Result<()> {
    let name = HSTRING::from(class_key());
    let status = unsafe { RegDeleteTreeW(HKEY_CLASSES_ROOT, &name) };
    if status.is_ok() || status == ERROR_FILE_NOT_FOUND {
        Ok(())
    } else {
        Err(status.into())
    }
}

fn set_string(key: &str, name: &str, value: &str) -> Result<()> {
    let key_name = HSTRING::from(key);
    let mut handle = HKEY::default();
    unsafe {
        RegCreateKeyExW(HKEY_CLASSES_ROOT, &key_name, None, PCWSTR::null(), REG_OPTION_NON_VOLATILE, KEY_WRITE, None, &mut handle, None)
            .ok()?;
    }
    let value_name = HSTRING::from(name);
    let data: Vec<u8> = value.encode_utf16().chain(std::iter::once(0)).flat_map(u16::to_le_bytes).collect();
    let status = unsafe { RegSetValueExW(handle, &value_name, None, REG_SZ, Some(&data)) };
    unsafe {
        let _ = RegCloseKey(handle);
    }
    status.ok()
}
