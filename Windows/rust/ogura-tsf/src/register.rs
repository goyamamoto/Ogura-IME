//! Registration with COM and TSF.
//!
//! Adapted from azooKey-Windows crates/client/src/register.rs (MIT, Copyright (c) 2026 fkunn1326), with Ogura's own
//! class, profile and the categories this text service supports.

use windows::core::{Result, GUID};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED};
use windows::Win32::UI::Input::KeyboardAndMouse::HKL;
use windows::Win32::UI::TextServices::{
    CLSID_TF_CategoryMgr, CLSID_TF_InputProcessorProfiles, ITfCategoryMgr, ITfInputProcessorProfileMgr, ITfInputProcessorProfiles,
    GUID_TFCAT_DISPLAYATTRIBUTEPROVIDER, GUID_TFCAT_TIPCAP_COMLESS, GUID_TFCAT_TIPCAP_IMMERSIVESUPPORT,
    GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT, GUID_TFCAT_TIP_KEYBOARD,
};

use crate::globals::{CLSID_TEXT_SERVICE, GUID_PROFILE, LANGID_JAPANESE, NAME};
use crate::registry;

/// What the text service is and supports: a keyboard text service with display attributes, usable in immersive (Store)
/// apps and shown in the system tray. Not claimed (not implemented yet): UI elements (UI-less mode) and the input-mode
/// compartment
const CATEGORIES: [GUID; 5] = [
    GUID_TFCAT_TIP_KEYBOARD,
    GUID_TFCAT_DISPLAYATTRIBUTEPROVIDER,
    GUID_TFCAT_TIPCAP_COMLESS,
    GUID_TFCAT_TIPCAP_IMMERSIVESUPPORT,
    GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT,
];

/// COM, for the duration of a registration
struct Com;

impl Com {
    fn new() -> Self {
        // Already initialized in another way is fine: the calls below work in either apartment
        let _ = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
        Self
    }
}

impl Drop for Com {
    fn drop(&mut self) {
        unsafe { CoUninitialize() };
    }
}

pub fn register() -> Result<()> {
    let _com = Com::new();
    let dll_path = registry::module_path()?;
    registry::register_class(&dll_path)?;
    unsafe {
        let profiles: ITfInputProcessorProfileMgr = CoCreateInstance(&CLSID_TF_InputProcessorProfiles, None, CLSCTX_INPROC_SERVER)?;
        let description: Vec<u16> = NAME.encode_utf16().collect();
        // No icon yet: the system shows its own
        profiles.RegisterProfile(&CLSID_TEXT_SERVICE, LANGID_JAPANESE, &GUID_PROFILE, &description, &[], 0, HKL::default(), 0, true, 0)?;
        let categories: ITfCategoryMgr = CoCreateInstance(&CLSID_TF_CategoryMgr, None, CLSCTX_INPROC_SERVER)?;
        for category in CATEGORIES {
            categories.RegisterCategory(&CLSID_TEXT_SERVICE, &category, &CLSID_TEXT_SERVICE)?;
        }
    }
    Ok(())
}

/// Undoes `register`, as far as each part is there
pub fn unregister() -> Result<()> {
    let _com = Com::new();
    let mut first_error = None;
    unsafe {
        match CoCreateInstance::<_, ITfInputProcessorProfileMgr>(&CLSID_TF_InputProcessorProfiles, None, CLSCTX_INPROC_SERVER) {
            Ok(profiles) => {
                if let Err(error) = profiles.UnregisterProfile(&CLSID_TEXT_SERVICE, LANGID_JAPANESE, &GUID_PROFILE, 0) {
                    first_error.get_or_insert(error);
                }
            }
            Err(error) => {
                first_error.get_or_insert(error);
            }
        }
        match CoCreateInstance::<_, ITfCategoryMgr>(&CLSID_TF_CategoryMgr, None, CLSCTX_INPROC_SERVER) {
            Ok(categories) => {
                for category in CATEGORIES {
                    let _ = categories.UnregisterCategory(&CLSID_TEXT_SERVICE, &category, &CLSID_TEXT_SERVICE);
                }
            }
            Err(error) => {
                first_error.get_or_insert(error);
            }
        }
        // UnregisterProfile and UnregisterCategory remove only their own values: the text service's key under
        // HKLM\SOFTWARE\Microsoft\CTF\TIP stays behind as empty keys (seen on Windows 11). Unregister removes it whole
        match CoCreateInstance::<_, ITfInputProcessorProfiles>(&CLSID_TF_InputProcessorProfiles, None, CLSCTX_INPROC_SERVER) {
            Ok(profiles) => {
                if let Err(error) = profiles.Unregister(&CLSID_TEXT_SERVICE) {
                    first_error.get_or_insert(error);
                }
            }
            Err(error) => {
                first_error.get_or_insert(error);
            }
        }
    }
    if let Err(error) = registry::unregister_class() {
        first_error.get_or_insert(error);
    }
    first_error.map_or(Ok(()), Err)
}
