//! The text service's identity and the module's counters

use std::sync::atomic::{AtomicUsize, Ordering};

use windows::core::GUID;
use windows::Win32::Foundation::HMODULE;

/// The text service's class. Ogura's own: generated for it, not shared with any other input method
pub const CLSID_TEXT_SERVICE: GUID = GUID::from_u128(0x81e17460_64d2_4ee7_b7f2_979c2bc901e1);

/// Its profile for Japanese
pub const GUID_PROFILE: GUID = GUID::from_u128(0xf4b586d6_2a87_4d9d_a470_ccd635e6907e);

/// The look of the text being typed (a plain underline)
pub const GUID_DISPLAY_ATTRIBUTE_INPUT: GUID = GUID::from_u128(0x2e6870f4_791f_47b2_82eb_25e39612f04b);

/// The look of the clause being converted (a bold underline on a light background)
pub const GUID_DISPLAY_ATTRIBUTE_FOCUSED: GUID = GUID::from_u128(0xe1caab72_cdfa_4638_bf76_85485243420a);

/// The name the system shows
pub const NAME: &str = "Ogura";

/// Japanese (ja-JP)
pub const LANGID_JAPANESE: u16 = 0x0411;

/// This DLL's module handle, set when it is loaded
pub static MODULE: AtomicUsize = AtomicUsize::new(0);

/// Objects of this DLL alive, and locks taken on its class factory: it may be unloaded when both are none
pub static OBJECTS: AtomicUsize = AtomicUsize::new(0);
pub static LOCKS: AtomicUsize = AtomicUsize::new(0);

pub fn module() -> HMODULE {
    HMODULE(MODULE.load(Ordering::SeqCst) as *mut core::ffi::c_void)
}

/// Counts an object of this DLL while it lives
pub struct ObjectCount;

impl ObjectCount {
    pub fn new() -> Self {
        OBJECTS.fetch_add(1, Ordering::SeqCst);
        Self
    }
}

impl Drop for ObjectCount {
    fn drop(&mut self) {
        OBJECTS.fetch_sub(1, Ordering::SeqCst);
    }
}
