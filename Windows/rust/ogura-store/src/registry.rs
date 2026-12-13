//! The store itself: `HKCU\Software\Ogura`

use ogura_protocol::Settings;
use windows::core::{Result, HSTRING};
use windows::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_MORE_DATA};
use windows::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegDeleteValueW, RegGetValueW, RegSetValueExW, HKEY, HKEY_CURRENT_USER, KEY_WRITE,
    REG_DWORD, REG_OPTION_NON_VOLATILE, REG_SZ, REG_VALUE_TYPE, RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};

use crate::{Stored, KEY};

/// The settings kept for this user (all absent when nothing was ever stored)
pub fn load() -> Settings {
    crate::settings(read)
}

/// One value of the store, when it is there as a DWORD or a string
pub fn read(name: &str) -> Option<Stored> {
    let (key, name) = (HSTRING::from(KEY), HSTRING::from(name));
    let mut number = 0u32;
    let mut size = std::mem::size_of::<u32>() as u32;
    let status = unsafe {
        RegGetValueW(HKEY_CURRENT_USER, &key, &name, RRF_RT_REG_DWORD, None, Some((&mut number as *mut u32).cast()), Some(&mut size))
    };
    if status.is_ok() {
        return Some(Stored::Number(number));
    }
    let mut units = vec![0u16; 64];
    loop {
        let mut size = (units.len() * 2) as u32;
        let status = unsafe {
            RegGetValueW(HKEY_CURRENT_USER, &key, &name, RRF_RT_REG_SZ, None, Some(units.as_mut_ptr().cast()), Some(&mut size))
        };
        if status == ERROR_MORE_DATA && units.len() < 4096 {
            units.resize(units.len() * 4, 0);
            continue;
        }
        if status.is_err() {
            return None;
        }
        let length = units.iter().position(|&unit| unit == 0).unwrap_or(units.len());
        return Some(Stored::Text(String::from_utf16_lossy(&units[..length])));
    }
}

/// Keeps `settings`: each setting's value written, or removed when the setting is absent
pub fn save(settings: &Settings) -> Result<()> {
    let mut key = HKEY::default();
    unsafe {
        RegCreateKeyExW(HKEY_CURRENT_USER, &HSTRING::from(KEY), None, None, REG_OPTION_NON_VOLATILE, KEY_WRITE, None, &mut key, None)
            .ok()?;
    }
    let written = crate::values(settings).into_iter().try_for_each(|(name, value)| write(key, name, value));
    unsafe {
        let _ = RegCloseKey(key);
    }
    written
}

fn write(key: HKEY, name: &str, value: Option<Stored>) -> Result<()> {
    let name = HSTRING::from(name);
    let (kind, bytes): (REG_VALUE_TYPE, Vec<u8>) = match value {
        None => {
            let status = unsafe { RegDeleteValueW(key, &name) };
            return if status.is_ok() || status == ERROR_FILE_NOT_FOUND { Ok(()) } else { status.ok() };
        }
        Some(Stored::Number(number)) => (REG_DWORD, number.to_le_bytes().to_vec()),
        Some(Stored::Text(text)) => (REG_SZ, text.encode_utf16().chain(std::iter::once(0)).flat_map(u16::to_le_bytes).collect()),
    };
    unsafe { RegSetValueExW(key, &name, None, kind, Some(&bytes)).ok() }
}
