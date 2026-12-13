//! The keyboard's open/close compartment, kept in step with Ogura's mode.
//!
//! TSF keeps one value per thread, `GUID_COMPARTMENT_KEYBOARD_OPENCLOSE`: open while an input method converts, closed
//! while the keys go to the app as they are. Windows shows it (the taskbar's あ and A) and apps set it (a spreadsheet's
//! cell that wants Latin letters, say). Ogura's mode is the server's (`View.mode`: hiragana or Latin letters), per input:
//! the text service writes the compartment when a view's mode differs from it, and tells the server when someone else
//! changed it. Open is Japanese, closed is Latin letters.

use windows::core::{Interface, Result, GUID};
use windows::Win32::System::Variant::{VARIANT, VARIANT_0, VARIANT_0_0, VARIANT_0_0_0, VT_EMPTY, VT_I4};
use windows::Win32::UI::TextServices::{
    ITfCompartment, ITfCompartmentEventSink, ITfCompartmentMgr, ITfSource, ITfThreadMgr, GUID_COMPARTMENT_KEYBOARD_OPENCLOSE,
};

use ogura_protocol::Mode;

pub const OPEN_CLOSE: GUID = GUID_COMPARTMENT_KEYBOARD_OPENCLOSE;

/// The thread's open/close compartment, and this text service's sink on it
pub struct OpenClose {
    compartment: ITfCompartment,
    cookie: Option<u32>,
}

impl OpenClose {
    /// The compartment of the thread, with `sink` told of each change
    pub fn new(thread_mgr: &ITfThreadMgr, sink: &ITfCompartmentEventSink) -> Result<Self> {
        let compartment = unsafe { thread_mgr.cast::<ITfCompartmentMgr>()?.GetCompartment(&OPEN_CLOSE)? };
        let cookie = unsafe { compartment.cast::<ITfSource>()?.AdviseSink(&ITfCompartmentEventSink::IID, sink) }.ok();
        Ok(Self { compartment, cookie })
    }

    pub fn compartment(&self) -> &ITfCompartment {
        &self.compartment
    }
}

impl Drop for OpenClose {
    fn drop(&mut self) {
        if let (Some(cookie), Ok(source)) = (self.cookie.take(), self.compartment.cast::<ITfSource>()) {
            let _ = unsafe { source.UnadviseSink(cookie) };
        }
    }
}

/// Whether the compartment is open; None while nothing has set it
pub fn is_open(compartment: &ITfCompartment) -> Option<bool> {
    let value = unsafe { compartment.GetValue() }.ok()?;
    let inner = unsafe { &value.Anonymous.Anonymous };
    if inner.vt == VT_EMPTY {
        return None;
    }
    // TSF keeps it as a VT_I4 (other input methods write it so too)
    (inner.vt == VT_I4).then(|| unsafe { inner.Anonymous.lVal } != 0)
}

/// Sets the compartment, as the text service `client_id`
pub fn set_open(compartment: &ITfCompartment, client_id: u32, open: bool) -> Result<()> {
    let value = VARIANT {
        Anonymous: VARIANT_0 {
            Anonymous: std::mem::ManuallyDrop::new(VARIANT_0_0 {
                vt: VT_I4,
                wReserved1: 0,
                wReserved2: 0,
                wReserved3: 0,
                Anonymous: VARIANT_0_0_0 { lVal: i32::from(open) },
            }),
        },
    };
    unsafe { compartment.SetValue(client_id, &value) }
}

/// The mode an open/close value means: nothing set yet is Japanese, as the server starts each input
pub fn mode_of(open: Option<bool>) -> Mode {
    match open {
        Some(false) => Mode::Latin,
        _ => Mode::Japanese,
    }
}

pub fn is_open_mode(mode: Mode) -> bool {
    mode == Mode::Japanese
}

/// `is_open` of the compartment, when there is one
pub fn is_open_value(open_close: Option<&OpenClose>) -> Option<bool> {
    open_close.and_then(|open_close| is_open(open_close.compartment()))
}
