//! A window with one plain edit control (the `EDIT` class), for tests/type-in-edit.ps1. A plain edit control types
//! through the IMM32 layer, as many classic Win32 apps do: TSF calls the text service's `OnTestKeyDown` before
//! `OnKeyDown` there, where Notepad calls `OnKeyDown` alone.
//!
//! On start it makes Ogura the input method of this process (`ITfInputProcessorProfileMgr::ActivateProfile`, the
//! process's own: the x64 build on an ARM64 PC loads the x64 text service), and writes the window and the HRESULT to the
//! file its first argument names. No crates: the few Win32 calls are declared here. Built with the C runtime linked
//! statically, so that it runs on a Windows without the Visual C++ redistributable.
#![windows_subsystem = "windows"]

use std::ffi::c_void;
use std::ptr::null_mut;

#[repr(C)]
struct Guid(u32, u16, u16, [u8; 8]);

#[repr(C)]
struct Msg {
    hwnd: *mut c_void,
    message: u32,
    wparam: usize,
    lparam: isize,
    time: u32,
    point: [i32; 2],
    private: u32,
}

#[link(name = "user32")]
extern "system" {
    fn CreateWindowExW(
        ex_style: u32,
        class: *const u16,
        name: *const u16,
        style: u32,
        x: i32,
        y: i32,
        width: i32,
        height: i32,
        parent: *mut c_void,
        menu: *mut c_void,
        instance: *mut c_void,
        param: *mut c_void,
    ) -> *mut c_void;
    fn GetMessageW(msg: *mut Msg, hwnd: *mut c_void, min: u32, max: u32) -> i32;
    fn TranslateMessage(msg: *const Msg) -> i32;
    fn DispatchMessageW(msg: *const Msg) -> isize;
    fn SetFocus(hwnd: *mut c_void) -> *mut c_void;
}

#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *mut c_void, flags: u32) -> i32;
    fn CoCreateInstance(clsid: *const Guid, outer: *mut c_void, context: u32, iid: *const Guid, out: *mut *mut c_void) -> i32;
}

/// CLSID_TF_InputProcessorProfiles
const PROFILES: Guid = Guid(0x33C53A50, 0xF456, 0x4884, [0xB0, 0x49, 0x85, 0xFD, 0x64, 0x3E, 0xCF, 0xED]);
/// IID_ITfInputProcessorProfileMgr
const PROFILE_MGR: Guid = Guid(0x71C6E74C, 0x0F28, 0x11D8, [0xA8, 0x2A, 0x00, 0x06, 0x5B, 0x84, 0x43, 0x5C]);
/// Ogura's text service and its Japanese profile (rust/ogura-tsf/src/globals.rs)
const OGURA: Guid = Guid(0x81E17460, 0x64D2, 0x4EE7, [0xB7, 0xF2, 0x97, 0x9C, 0x2B, 0xC9, 0x01, 0xE1]);
const OGURA_PROFILE: Guid = Guid(0xF4B586D6, 0x2A87, 0x4D9D, [0xA4, 0x70, 0xCC, 0xD6, 0x35, 0xE6, 0x90, 0x7E]);

const COINIT_APARTMENTTHREADED: u32 = 2;
const CLSCTX_INPROC_SERVER: u32 = 1;
const TF_PROFILETYPE_INPUTPROCESSOR: u32 = 1;
const TF_IPPMF_FORPROCESS: u32 = 0x1000_0000;
const JAPANESE: u16 = 0x0411;
// WS_OVERLAPPEDWINDOW | WS_VISIBLE | WS_VSCROLL, and ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN
const STYLE: u32 = 0x00CF_0000 | 0x1000_0000 | 0x0020_0000 | 0x0004 | 0x0040 | 0x1000;

/// ITfInputProcessorProfileMgr::ActivateProfile, the first method after IUnknown's three
type ActivateProfile =
    unsafe extern "system" fn(this: *mut c_void, kind: u32, langid: u16, clsid: *const Guid, profile: *const Guid, hkl: *mut c_void, flags: u32) -> i32;

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

fn main() {
    let status = std::env::args().nth(1);
    unsafe {
        CoInitializeEx(null_mut(), COINIT_APARTMENTTHREADED);
        let hwnd = CreateWindowExW(0, wide("EDIT").as_ptr(), wide("").as_ptr(), STYLE, 40, 40, 640, 240, null_mut(), null_mut(), null_mut(), null_mut());
        SetFocus(hwnd);
        let mut manager: *mut c_void = null_mut();
        let mut result = CoCreateInstance(&PROFILES, null_mut(), CLSCTX_INPROC_SERVER, &PROFILE_MGR, &mut manager);
        if result >= 0 {
            let vtable = *(manager as *const *const usize);
            let activate: ActivateProfile = std::mem::transmute(*vtable.add(3));
            result = activate(manager, TF_PROFILETYPE_INPUTPROCESSOR, JAPANESE, &OGURA, &OGURA_PROFILE, null_mut(), TF_IPPMF_FORPROCESS);
        }
        if let Some(path) = status {
            let _ = std::fs::write(path, format!("window 0x{:X} ActivateProfile 0x{:08X}\n", hwnd as usize, result as u32));
        }
        let mut msg: Msg = std::mem::zeroed();
        while GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}
