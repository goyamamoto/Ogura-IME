//! The input mode's button: what the taskbar shows beside the language (あ or A), and a click on it switches the mode.
//!
//! Windows 8 and later show a text service's language-bar button with the item `GUID_LBI_INPUTMODE` in the taskbar
//! (the text service is registered with `GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT`); the open/close compartment alone shows
//! nothing there (measured: only the language, 日本, is shown). The button shows the compartment: あ while open
//! (Japanese), A while closed (Latin letters). A left click turns the compartment over, which the text service then
//! tells the server, as for any other change of it (mode.rs).

use std::cell::RefCell;

use windows::core::{implement, ComObject, Interface, Ref, Result, BOOL, BSTR, GUID, PCWSTR};
use windows::Win32::Foundation::{COLORREF, E_INVALIDARG, POINT, RECT};
use windows::Win32::Graphics::Gdi::{
    CreateBitmap, CreateCompatibleDC, CreateDIBSection, CreateFontW, DeleteDC, DeleteObject, DrawTextW, GdiFlush, SelectObject,
    SetBkMode, SetTextColor, ANTIALIASED_QUALITY, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, CLIP_DEFAULT_PRECIS, DEFAULT_CHARSET,
    DIB_RGB_COLORS, DT_CENTER, DT_NOPREFIX, DT_SINGLELINE, DT_VCENTER, FW_NORMAL, HBITMAP, HGDIOBJ, OUT_DEFAULT_PRECIS, TRANSPARENT,
};
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_DWORD};
use windows::Win32::UI::HiDpi::GetDpiForSystem;
use windows::Win32::UI::TextServices::{
    ITfCompartment, ITfLangBarItem, ITfLangBarItemButton, ITfLangBarItemButton_Impl, ITfLangBarItemMgr, ITfLangBarItemSink,
    ITfLangBarItem_Impl, ITfMenu, ITfSource, ITfSource_Impl, ITfThreadMgr, TfLBIClick, GUID_LBI_INPUTMODE, TF_LANGBARITEMINFO,
    TF_LBI_CLK_LEFT, TF_LBI_CLK_RIGHT, TF_LBI_ICON, TF_LBI_STATUS, TF_LBI_STYLE_BTN_BUTTON, TF_LBI_STYLE_SHOWNINTRAY, TF_LBI_TEXT, TF_LBI_TOOLTIP,
};
use windows::Win32::UI::WindowsAndMessaging::{CreateIconIndirect, HICON, ICONINFO};

use crate::globals::{ObjectCount, CLSID_TEXT_SERVICE};
use crate::{key_log, mode};

/// The cookie of the one sink the button keeps
const SINK_COOKIE: u32 = 1;

#[implement(ITfLangBarItemButton, ITfLangBarItem, ITfSource)]
pub struct ModeButton {
    compartment: ITfCompartment,
    client_id: u32,
    sink: RefCell<Option<ITfLangBarItemSink>>,
    _count: ObjectCount,
}

/// The button added to the thread's language bar; removed when dropped
pub struct Added {
    manager: ITfLangBarItemMgr,
    button: ComObject<ModeButton>,
}

impl Added {
    pub fn new(thread_mgr: &ITfThreadMgr, compartment: &ITfCompartment, client_id: u32) -> Result<Self> {
        let manager: ITfLangBarItemMgr = thread_mgr.cast()?;
        let button =
            ComObject::new(ModeButton { compartment: compartment.clone(), client_id, sink: RefCell::new(None), _count: ObjectCount::new() });
        unsafe { manager.AddItem(&button.to_interface::<ITfLangBarItem>())? };
        Ok(Self { manager, button })
    }

    /// The compartment changed: the taskbar asks for the icon and the text again
    pub fn update(&self) {
        let sink = self.button.sink.borrow().clone();
        if let Some(sink) = sink {
            let _ = unsafe { sink.OnUpdate(TF_LBI_ICON | TF_LBI_TEXT | TF_LBI_TOOLTIP | TF_LBI_STATUS) };
        }
    }
}

impl Drop for Added {
    fn drop(&mut self) {
        let _ = unsafe { self.manager.RemoveItem(&self.button.to_interface::<ITfLangBarItem>()) };
    }
}

impl ModeButton {
    fn is_open(&self) -> bool {
        mode::is_open(&self.compartment).unwrap_or(true)
    }
}

fn bstr(text: &str) -> BSTR {
    BSTR::from(text)
}

impl ITfLangBarItem_Impl for ModeButton_Impl {
    fn GetInfo(&self, info: *mut TF_LANGBARITEMINFO) -> Result<()> {
        if info.is_null() {
            return Err(E_INVALIDARG.into());
        }
        let mut description = [0u16; 32];
        for (slot, unit) in description.iter_mut().zip("入力モード".encode_utf16()) {
            *slot = unit;
        }
        unsafe {
            *info = TF_LANGBARITEMINFO {
                clsidService: CLSID_TEXT_SERVICE,
                guidItem: GUID_LBI_INPUTMODE,
                dwStyle: TF_LBI_STYLE_BTN_BUTTON | TF_LBI_STYLE_SHOWNINTRAY,
                ulSort: 0,
                szDescription: description,
            };
        }
        Ok(())
    }

    fn GetStatus(&self) -> Result<u32> {
        Ok(0)
    }

    fn Show(&self, _show: BOOL) -> Result<()> {
        Ok(())
    }

    fn GetTooltipString(&self) -> Result<BSTR> {
        Ok(bstr(if self.is_open() { "Ogura: ひらがな" } else { "Ogura: 英字" }))
    }
}

impl ITfLangBarItemButton_Impl for ModeButton_Impl {
    fn OnClick(&self, click: TfLBIClick, _point: &POINT, _area: *const RECT) -> Result<()> {
        key_log::line(|| format!("mode button: click {}", click.0));
        if click == TF_LBI_CLK_LEFT {
            // Turned over as any other change of the compartment: the text service tells the server
            mode::set_open(&self.compartment, self.client_id, !self.is_open())?;
        } else if click == TF_LBI_CLK_RIGHT {
            // Windows 11's taskbar tells the right click here and asks for no menu (InitMenu is not called: measured,
            // Windows/docs/development.md): the settings window opens at once
            open_settings();
        }
        Ok(())
    }

    /// The menu of the language bar when it floats (Windows 10's, if turned on): 設定…
    fn InitMenu(&self, menu: Ref<ITfMenu>) -> Result<()> {
        key_log::line(|| "mode button: menu asked for".into());
        let menu = menu.ok()?;
        let text: Vec<u16> = "設定…".encode_utf16().collect();
        unsafe { menu.AddMenuItem(MENU_SETTINGS, 0, HBITMAP::default(), HBITMAP::default(), &text, std::ptr::null_mut()) }
    }

    fn OnMenuSelect(&self, id: u32) -> Result<()> {
        key_log::line(|| format!("mode button: menu item {id}"));
        if id == MENU_SETTINGS {
            open_settings();
        }
        Ok(())
    }

    fn GetIcon(&self) -> Result<HICON> {
        // A new icon each time: the caller destroys it
        icon(if self.is_open() { "あ" } else { "A" })
    }

    fn GetText(&self) -> Result<BSTR> {
        Ok(bstr(if self.is_open() { "あ" } else { "A" }))
    }
}

impl ITfSource_Impl for ModeButton_Impl {
    fn AdviseSink(&self, iid: *const GUID, sink: Ref<windows::core::IUnknown>) -> Result<u32> {
        if iid.is_null() || unsafe { *iid } != ITfLangBarItemSink::IID {
            return Err(windows::Win32::System::Ole::CONNECT_E_CANNOTCONNECT.into());
        }
        let sink: ITfLangBarItemSink = sink.ok()?.cast()?;
        *self.sink.borrow_mut() = Some(sink);
        Ok(SINK_COOKIE)
    }

    fn UnadviseSink(&self, cookie: u32) -> Result<()> {
        if cookie != SINK_COOKIE {
            return Err(windows::Win32::System::Ole::CONNECT_E_NOCONNECTION.into());
        }
        *self.sink.borrow_mut() = None;
        Ok(())
    }
}

/// The menu's item that opens the settings window
const MENU_SETTINGS: u32 = 1;

/// Starts the settings program from this DLL's folder (ogura-settings.exe, which brings an open window of its own to the
/// front instead of opening another)
fn open_settings() {
    let Ok(dll) = crate::registry::module_path() else {
        return;
    };
    let program = std::path::Path::new(&dll).with_file_name("ogura-settings.exe");
    let started = std::process::Command::new(&program).spawn();
    key_log::line(|| format!("settings: {} {}", program.display(), if started.is_ok() { "started" } else { "not started" }));
}

/// Whether the taskbar is light (Windows' "SystemUsesLightTheme"); light when not set
fn light_taskbar() -> bool {
    let mut value = 1u32;
    let mut size = std::mem::size_of::<u32>() as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            windows::core::w!("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
            windows::core::w!("SystemUsesLightTheme"),
            RRF_RT_REG_DWORD,
            None,
            Some((&mut value as *mut u32).cast()),
            Some(&mut size),
        )
    };
    status.is_err() || value != 0
}

/// An icon of the taskbar's small size with `text` drawn in it, dark on a light taskbar and light on a dark one
fn icon(text: &str) -> Result<HICON> {
    let size = (16 * unsafe { GetDpiForSystem() } / 96).max(16) as i32;
    let header = BITMAPINFOHEADER {
        biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
        biWidth: size,
        // Top-down
        biHeight: -size,
        biPlanes: 1,
        biBitCount: 32,
        biCompression: BI_RGB.0,
        ..Default::default()
    };
    let info = BITMAPINFO { bmiHeader: header, ..Default::default() };
    unsafe {
        let dc = CreateCompatibleDC(None);
        let mut bits: *mut core::ffi::c_void = std::ptr::null_mut();
        let color = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0)?;
        let previous_bitmap = SelectObject(dc, HGDIOBJ(color.0));
        // White text on black (the DIB starts zeroed), its brightness made the alpha below
        let face: Vec<u16> = "Yu Gothic UI".encode_utf16().chain(std::iter::once(0)).collect();
        let font = CreateFontW(
            -(size * 7 / 8),
            0,
            0,
            0,
            FW_NORMAL.0 as i32,
            0,
            0,
            0,
            DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS,
            CLIP_DEFAULT_PRECIS,
            ANTIALIASED_QUALITY,
            0,
            PCWSTR(face.as_ptr()),
        );
        let previous_font = SelectObject(dc, HGDIOBJ(font.0));
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, COLORREF(0x00FF_FFFF));
        let mut rect = RECT { left: 0, top: 0, right: size, bottom: size };
        let mut units: Vec<u16> = text.encode_utf16().collect();
        DrawTextW(dc, &mut units, &mut rect, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        let _ = GdiFlush();
        let (red, green, blue) = if light_taskbar() { (0u32, 0u32, 0u32) } else { (255u32, 255u32, 255u32) };
        let pixels = std::slice::from_raw_parts_mut(bits.cast::<u32>(), (size * size) as usize);
        for pixel in pixels.iter_mut() {
            let alpha = (*pixel & 0xFF).max((*pixel >> 8) & 0xFF).max((*pixel >> 16) & 0xFF);
            // Premultiplied BGRA
            *pixel = (alpha << 24) | ((red * alpha / 255) << 16) | ((green * alpha / 255) << 8) | (blue * alpha / 255);
        }
        SelectObject(dc, previous_font);
        SelectObject(dc, previous_bitmap);
        let _ = DeleteObject(HGDIOBJ(font.0));
        let _ = DeleteDC(dc);
        // The mask: all zero (the colour's alpha decides); monochrome rows are padded to 16 bits
        let mask_bits = vec![0u8; (((size + 15) / 16) * 2 * size) as usize];
        let mask = CreateBitmap(size, size, 1, 1, Some(mask_bits.as_ptr().cast()));
        let made = CreateIconIndirect(&ICONINFO { fIcon: true.into(), xHotspot: 0, yHotspot: 0, hbmMask: mask, hbmColor: color });
        let _ = DeleteObject(HGDIOBJ(mask.0));
        let _ = DeleteObject(HGDIOBJ(color.0));
        made
    }
}
