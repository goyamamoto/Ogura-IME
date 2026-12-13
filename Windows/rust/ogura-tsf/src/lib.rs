//! Ogura's text service for the Windows Text Services Framework.
//!
//! A thin shell: it sends each key to Ogura's conversion server over a named pipe (`connection`) and shows what the
//! server answers, the text being typed as a composition and the text committed. It makes no decisions about the input.
//!
//! The DLL's exports, its registration, the class factory and the text service's structure are adapted from
//! azooKey-Windows `crates/client` (Copyright (c) 2026 fkunn1326, MIT License; see THIRD_PARTY_NOTICES.md). Each file
//! that takes from it says so at its top.
//!
//! Windows only: on another system this crate is empty.
#![cfg(windows)]

mod candidate_window;
mod composition;
mod connection;
mod display_attribute;
mod edit_session;
mod ffi;
mod globals;
mod keyboard;
#[cfg(test)]
mod live_server_test;
mod key_log;
mod message_window;
mod mode;
mod mode_button;
mod pipe;
mod register;
mod registry;
mod server_start;
mod text_service;

use std::ffi::c_void;
use std::sync::atomic::Ordering;

use windows::core::{Interface, GUID, HRESULT};
use windows::Win32::Foundation::{CLASS_E_CLASSNOTAVAILABLE, E_POINTER, HINSTANCE, S_FALSE, S_OK};
use windows::Win32::System::Com::IClassFactory;
use windows::Win32::System::Ole::SELFREG_E_CLASS;
use windows::Win32::System::SystemServices::DLL_PROCESS_ATTACH;

// Adapted from azooKey-Windows crates/client/src/lib.rs (MIT, Copyright (c) 2026 fkunn1326): the exports a COM server
// has, and DllMain keeping the module's handle

#[no_mangle]
extern "system" fn DllMain(module: HINSTANCE, reason: u32, _reserved: *mut c_void) -> bool {
    if reason == DLL_PROCESS_ATTACH {
        globals::MODULE.store(module.0 as usize, Ordering::SeqCst);
    }
    true
}

/// The class factory of the text service, for TSF (and for COM when the text service is registered)
///
/// # Safety
/// The pointers are COM's: valid for reading (`clsid`, `iid`) and writing (`result`)
#[no_mangle]
unsafe extern "system" fn DllGetClassObject(clsid: *const GUID, iid: *const GUID, result: *mut *mut c_void) -> HRESULT {
    if clsid.is_null() || iid.is_null() || result.is_null() {
        return E_POINTER;
    }
    *result = std::ptr::null_mut();
    if *clsid != globals::CLSID_TEXT_SERVICE {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    let factory: IClassFactory = text_service::ClassFactory.into();
    factory.query(iid, result)
}

#[no_mangle]
extern "system" fn DllCanUnloadNow() -> HRESULT {
    if globals::OBJECTS.load(Ordering::SeqCst) == 0 && globals::LOCKS.load(Ordering::SeqCst) == 0 {
        S_OK
    } else {
        S_FALSE
    }
}

/// Registers the text service: its class, its profile for Japanese, its categories (run by `regsvr32`, elevated)
#[no_mangle]
extern "system" fn DllRegisterServer() -> HRESULT {
    match register::register() {
        Ok(()) => S_OK,
        Err(_) => SELFREG_E_CLASS,
    }
}

#[no_mangle]
extern "system" fn DllUnregisterServer() -> HRESULT {
    match register::unregister() {
        Ok(()) => S_OK,
        Err(_) => SELFREG_E_CLASS,
    }
}
