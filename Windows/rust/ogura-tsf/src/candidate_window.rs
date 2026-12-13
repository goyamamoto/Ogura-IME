//! The candidate window: a Win32 window in the text service's thread that shows a page of the server's candidates as a
//! list, one candidate a row, numbered when the server numbers them, the selected one marked, below the clause being
//! converted. After the Mac's candidate window for horizontal text: the sizes, colours and rules are in
//! `ogura_candidates` (`look`, `list`); this file measures the text, draws, and shows the window.
//!
//! It never takes the focus or the keys (`WS_EX_NOACTIVATE`): the keys go to the server as ever, and the server's view
//! says what to show. Layered with per-pixel alpha (`UpdateLayeredWindow`), so that its corners are rounded and smooth
//! on Windows 10 and 11 alike; topmost, not in the task bar (`WS_EX_TOOLWINDOW`). Each view is drawn into a 32-bit DIB
//! and given to the window in one call, which repaints it in place: a new selection does not hide and show it again.
//! The shapes are drawn by `ogura_candidates::raster`, the text by GDI with ClearType on the opaque background (as the
//! window shows it), and the alpha is set last, as GDI's text clears it.
//!
//! Per-monitor DPI aware: it is made and moved in that DPI context whatever the app's, so its pixels are the screen's;
//! the clause's place, in the app's coordinates, is made physical first (`physical`). Light or dark follows Windows' app
//! mode (`AppsUseLightTheme`), read each time the window is shown after being hidden.

use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};

use ogura_candidates::list::{lay_out, Layout, Measured};
use ogura_candidates::look::{Metrics, Palette};
use ogura_candidates::raster::{Canvas, Shape};
use ogura_candidates::{place, scale, Content, Rect};
use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::{COLORREF, HINSTANCE, HWND, LPARAM, LRESULT, POINT, RECT, SIZE, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, CreateFontW, DeleteDC, DeleteObject, DrawTextW, GdiFlush, GetMonitorInfoW,
    GetSysColor, GetTextExtentPoint32W, GetTextFaceW, MonitorFromRect, SelectObject, SetBkMode, SetTextColor, AC_SRC_ALPHA,
    AC_SRC_OVER, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, BLENDFUNCTION, CLEARTYPE_QUALITY, CLIP_DEFAULT_PRECIS, COLOR_HIGHLIGHT,
    COLOR_HIGHLIGHTTEXT, DEFAULT_CHARSET, DEFAULT_PITCH, DIB_RGB_COLORS, DRAW_TEXT_FORMAT, DT_END_ELLIPSIS, DT_LEFT,
    DT_NOPREFIX, DT_RIGHT, DT_SINGLELINE, DT_VCENTER, FW_NORMAL, HDC, HFONT, HGDIOBJ, MONITORINFO, MONITOR_DEFAULTTONEAREST,
    OUT_DEFAULT_PRECIS, TRANSPARENT,
};
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_DWORD};
use windows::Win32::UI::HiDpi::{
    GetAwarenessFromDpiAwarenessContext, GetDpiForMonitor, GetWindowDpiAwarenessContext,
    LogicalToPhysicalPointForPerMonitorDPI, SetThreadDpiAwarenessContext, DPI_AWARENESS_CONTEXT,
    DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, DPI_AWARENESS_PER_MONITOR_AWARE, MDT_EFFECTIVE_DPI,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, RegisterClassExW, SetWindowPos, SetWindowTextW, ShowWindow,
    SystemParametersInfoW, UpdateLayeredWindow, HWND_TOPMOST, MA_NOACTIVATE, NONCLIENTMETRICSW, SPI_GETNONCLIENTMETRICS,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_SHOWWINDOW, SW_HIDE, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, ULW_ALPHA,
    WM_MOUSEACTIVATE, WNDCLASSEXW, WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
};

use crate::globals::{self, ObjectCount};

const CLASS: PCWSTR = w!("Ogura.TextService.Candidates");

/// Between the clause and the window, in pixels at 96 dots per inch
const GAP: i32 = 2;
/// The system's UI font for Japanese on Windows 10 and 11; Windows' message font when it is not there
const FACE: &str = "Yu Gothic UI";

/// The fonts at one DPI
struct Fonts {
    dpi: u32,
    text: HFONT,
    number: HFONT,
    note: HFONT,
}

impl Fonts {
    fn new(dpi: u32) -> Self {
        let metrics = Metrics::at(dpi);
        let face = face();
        Self {
            dpi,
            text: font(metrics.text_size, &face),
            number: font(metrics.number_size, &face),
            note: font(metrics.note_size, &face),
        }
    }
}

impl Drop for Fonts {
    fn drop(&mut self) {
        for font in [self.text, self.number, self.note] {
            if !font.is_invalid() {
                unsafe {
                    let _ = DeleteObject(HGDIOBJ(font.0));
                }
            }
        }
    }
}

/// A font `size` pixels high (the em), with ClearType
fn font(size: i32, face: &[u16]) -> HFONT {
    unsafe {
        CreateFontW(
            -size,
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
            CLEARTYPE_QUALITY,
            DEFAULT_PITCH.0 as u32,
            PCWSTR(face.as_ptr()),
        )
    }
}

/// The face to use, ending in a zero: `FACE` when Windows has it (a font made with a missing face's name gets another
/// face), else the message font's
fn face() -> Vec<u16> {
    let wanted: Vec<u16> = FACE.encode_utf16().chain(std::iter::once(0)).collect();
    let probe = font(16, &wanted);
    let mut got = [0u16; 64];
    let length = unsafe {
        let dc = CreateCompatibleDC(None);
        let before = SelectObject(dc, HGDIOBJ(probe.0));
        let length = GetTextFaceW(dc, Some(&mut got));
        SelectObject(dc, before);
        let _ = DeleteDC(dc);
        let _ = DeleteObject(HGDIOBJ(probe.0));
        length
    };
    let got = String::from_utf16_lossy(&got[..got.iter().position(|&unit| unit == 0).unwrap_or(length.max(0) as usize)]);
    if got.eq_ignore_ascii_case(FACE) {
        return wanted;
    }
    let mut metrics = NONCLIENTMETRICSW { cbSize: std::mem::size_of::<NONCLIENTMETRICSW>() as u32, ..Default::default() };
    let read = unsafe {
        SystemParametersInfoW(
            SPI_GETNONCLIENTMETRICS,
            metrics.cbSize,
            Some((&mut metrics as *mut NONCLIENTMETRICSW).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    };
    match read {
        Ok(()) if metrics.lfMessageFont.lfFaceName[0] != 0 => {
            let name = &metrics.lfMessageFont.lfFaceName;
            name[..name.iter().position(|&unit| unit == 0).unwrap_or(name.len() - 1)]
                .iter()
                .copied()
                .chain(std::iter::once(0))
                .collect()
        }
        _ => wanted,
    }
}

/// Whether apps are light (Windows' "AppsUseLightTheme"); light when not set
fn light_apps() -> bool {
    let mut value = 1u32;
    let mut size = std::mem::size_of::<u32>() as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
            w!("AppsUseLightTheme"),
            RRF_RT_REG_DWORD,
            None,
            Some((&mut value as *mut u32).cast()),
            Some(&mut size),
        )
    };
    status.is_err() || value != 0
}

/// A system colour as 0xRRGGBB (Windows keeps them as 0x00BBGGRR)
fn system_colour(index: windows::Win32::Graphics::Gdi::SYS_COLOR_INDEX) -> u32 {
    let bgr = unsafe { GetSysColor(index) };
    ((bgr & 0xFF) << 16) | (bgr & 0xFF00) | ((bgr >> 16) & 0xFF)
}

fn colour(rgb: u32) -> COLORREF {
    COLORREF(((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF))
}

#[derive(Default)]
struct State {
    visible: bool,
    dark: bool,
    fonts: Option<Fonts>,
}

/// Sets the thread's DPI awareness for as long as it lives, and puts the one before back
struct DpiContext(DPI_AWARENESS_CONTEXT);

impl DpiContext {
    fn per_monitor() -> Self {
        Self(unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) })
    }
}

impl Drop for DpiContext {
    fn drop(&mut self) {
        if !self.0.is_invalid() {
            unsafe { SetThreadDpiAwarenessContext(self.0) };
        }
    }
}

pub struct CandidateWindow {
    window: HWND,
    state: RefCell<State>,
    _count: ObjectCount,
}

impl CandidateWindow {
    pub fn new() -> Option<Self> {
        register();
        let _dpi = DpiContext::per_monitor();
        let window = unsafe {
            CreateWindowExW(
                WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                CLASS,
                PCWSTR::null(),
                WS_POPUP,
                0,
                0,
                0,
                0,
                None,
                None,
                Some(HINSTANCE(globals::module().0)),
                None,
            )
        }
        .ok()?;
        Some(Self { window, state: RefCell::new(State::default()), _count: ObjectCount::new() })
    }

    /// Shows `content` below `anchor` (physical screen pixels: see `physical`)
    pub fn show(&self, content: &Content, anchor: RECT) {
        let _dpi = DpiContext::per_monitor();
        let monitor = unsafe { MonitorFromRect(&anchor, MONITOR_DEFAULTTONEAREST) };
        let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
        let work = if unsafe { GetMonitorInfoW(monitor, &mut info) }.as_bool() {
            info.rcWork
        } else {
            RECT { right: 800, bottom: 600, ..Default::default() }
        };
        let (mut dpi, mut unused) = (96u32, 0u32);
        if unsafe { GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi, &mut unused) }.is_err() || dpi == 0 {
            dpi = 96;
        }
        let Ok(mut state) = self.state.try_borrow_mut() else {
            return;
        };
        if !state.visible {
            state.dark = !light_apps();
        }
        if state.fonts.as_ref().map_or(true, |fonts| fonts.dpi != dpi) {
            state.fonts = Some(Fonts::new(dpi));
        }
        let Some(fonts) = state.fonts.as_ref() else {
            return;
        };
        let metrics = Metrics::at(dpi);
        let rows: Vec<Row> = content
            .cells
            .iter()
            .map(|cell| Row {
                number: cell.label.as_deref().map(wide).unwrap_or_default(),
                text: wide(&cell.text),
                note: cell.note.as_deref().map(wide).unwrap_or_default(),
            })
            .collect();
        let measured = measure(fonts, &rows);
        // Never wider than half the work area: a whole sentence's candidates are cut at the tail
        let maximum_width = (work.right - work.left) / 2;
        let layout = lay_out(
            &measured,
            content.numbered(),
            content.page.highlighted,
            content.page.start,
            content.page.total,
            maximum_width,
            &metrics,
        );
        let rect = place(rect_of(anchor), layout.width, layout.height, rect_of(work), scale(GAP, dpi));
        let palette = Palette::new(state.dark, system_colour(COLOR_HIGHLIGHT), system_colour(COLOR_HIGHLIGHTTEXT));
        let shown = draw(self.window, &layout, &rows, content.page.highlighted, fonts, &palette, &metrics, rect);
        // What it shows, as its text: for UI Automation, and for the tests (tests/candidates-in-notepad.ps1)
        let text = windows::core::HSTRING::from(text_of(content));
        unsafe {
            let _ = SetWindowTextW(self.window, &text);
            if !shown {
                // Not drawn: nothing old is left on the screen
                let _ = ShowWindow(self.window, SW_HIDE);
            } else {
                let _ = SetWindowPos(
                    self.window,
                    Some(HWND_TOPMOST),
                    0,
                    0,
                    0,
                    0,
                    SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW,
                );
            }
        }
        state.visible = shown;
    }

    pub fn hide(&self) {
        unsafe {
            let _ = ShowWindow(self.window, SW_HIDE);
        }
        if let Ok(mut state) = self.state.try_borrow_mut() {
            state.visible = false;
        }
    }
}

impl Drop for CandidateWindow {
    fn drop(&mut self) {
        unsafe {
            let _ = DestroyWindow(self.window);
        }
    }
}

/// A place in an app's window, in its coordinates, as physical screen pixels: an app that is not per-monitor aware has
/// its coordinates scaled by the system
pub fn physical(rect: RECT, window: Option<HWND>) -> RECT {
    let Some(window) = window else {
        return rect;
    };
    unsafe {
        let awareness = GetAwarenessFromDpiAwarenessContext(GetWindowDpiAwarenessContext(window));
        if awareness == DPI_AWARENESS_PER_MONITOR_AWARE {
            return rect;
        }
        let mut corners = [POINT { x: rect.left, y: rect.top }, POINT { x: rect.right, y: rect.bottom }];
        for corner in &mut corners {
            let _ = LogicalToPhysicalPointForPerMonitorDPI(Some(window), corner);
        }
        RECT { left: corners[0].x, top: corners[0].y, right: corners[1].x, bottom: corners[1].y }
    }
}

/// The candidates shown, separated by tabs, the selected one after a "*"
fn text_of(content: &Content) -> String {
    let cells = content.cells.iter().enumerate().map(|(index, cell)| {
        let mark = if content.page.highlighted == Some(index) { "*" } else { "" };
        format!("{mark}{}", cell.text)
    });
    cells.collect::<Vec<_>>().join("\t")
}

fn rect_of(rect: RECT) -> Rect {
    Rect::new(rect.left, rect.top, rect.right, rect.bottom)
}

fn win32_rect(rect: Rect) -> RECT {
    RECT { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

/// One row's strings, in UTF-16 (empty: none)
struct Row {
    number: Vec<u16>,
    text: Vec<u16>,
    note: Vec<u16>,
}

/// The rows' texts and notes measured with the window's fonts
fn measure(fonts: &Fonts, rows: &[Row]) -> Vec<Measured> {
    let width = |dc: HDC, text: &[u16]| {
        let mut size = SIZE::default();
        if !text.is_empty() {
            unsafe {
                let _ = GetTextExtentPoint32W(dc, text, &mut size);
            }
        }
        size.cx
    };
    unsafe {
        let dc = CreateCompatibleDC(None);
        let before = SelectObject(dc, HGDIOBJ(fonts.text.0));
        let texts: Vec<i32> = rows.iter().map(|row| width(dc, &row.text)).collect();
        SelectObject(dc, HGDIOBJ(fonts.note.0));
        let notes: Vec<i32> = rows.iter().map(|row| width(dc, &row.note)).collect();
        SelectObject(dc, before);
        let _ = DeleteDC(dc);
        texts.into_iter().zip(notes).map(|(text, note)| Measured { text, note }).collect()
    }
}

/// Draws the layout into a DIB and gives it to the window at `rect`; whether that worked
#[allow(clippy::too_many_arguments)]
fn draw(
    window: HWND,
    layout: &Layout,
    rows: &[Row],
    selected: Option<usize>,
    fonts: &Fonts,
    palette: &Palette,
    metrics: &Metrics,
    rect: Rect,
) -> bool {
    let (width, height) = (layout.width, layout.height);
    if width <= 0 || height <= 0 {
        return false;
    }
    let header = BITMAPINFOHEADER {
        biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
        biWidth: width,
        // Top-down
        biHeight: -height,
        biPlanes: 1,
        biBitCount: 32,
        biCompression: BI_RGB.0,
        ..Default::default()
    };
    let info = BITMAPINFO { bmiHeader: header, ..Default::default() };
    unsafe {
        let dc = CreateCompatibleDC(None);
        let mut bits: *mut core::ffi::c_void = std::ptr::null_mut();
        let Ok(bitmap) = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0) else {
            let _ = DeleteDC(dc);
            return false;
        };
        let before_bitmap = SelectObject(dc, HGDIOBJ(bitmap.0));
        let pixels = std::slice::from_raw_parts_mut(bits.cast::<u32>(), (width * height) as usize);
        let window_shape = Shape::new(Rect::new(0, 0, width, height), metrics.corner_radius.into());
        if let Some(mut canvas) = Canvas::new(pixels, width as usize, height as usize) {
            // The border, then the background inside it
            canvas.fill_all(palette.border);
            let border = f64::from(metrics.border_width);
            let mut inside = window_shape;
            inside.area.left += border;
            inside.area.top += border;
            inside.area.right -= border;
            inside.area.bottom -= border;
            inside.radius = (inside.radius - border).max(0.0);
            canvas.fill(&inside, palette.background);
            for separator in &layout.separators {
                canvas.fill(&Shape::new(*separator, 0.0), palette.separator);
            }
            if let Some(selection) = layout.selection {
                canvas.fill(&Shape::capsule(selection), palette.selection);
            }
            if let Some(indicator) = layout.indicator {
                canvas.fill(&Shape::capsule(indicator.track), palette.indicator_track);
                canvas.fill(&Shape::capsule(indicator.thumb), palette.indicator_thumb);
            }
        }

        SetBkMode(dc, TRANSPARENT);
        let before_font = SelectObject(dc, HGDIOBJ(fonts.text.0));
        let line = DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX;
        for (index, (row, placed)) in rows.iter().zip(&layout.rows).enumerate() {
            let chosen = selected == Some(index);
            if let Some(number) = placed.number.filter(|_| !row.number.is_empty()) {
                SelectObject(dc, HGDIOBJ(fonts.number.0));
                SetTextColor(dc, colour(if chosen { palette.selected_number } else { palette.number }));
                text_out(dc, &row.number, number, line | DT_LEFT);
            }
            SelectObject(dc, HGDIOBJ(fonts.text.0));
            SetTextColor(dc, colour(if chosen { palette.selected_text } else { palette.text }));
            let cut = if placed.cut { DT_END_ELLIPSIS } else { DRAW_TEXT_FORMAT(0) };
            text_out(dc, &row.text, placed.text, line | DT_LEFT | cut);
            if let Some(note) = placed.note.filter(|_| !row.note.is_empty()) {
                SelectObject(dc, HGDIOBJ(fonts.note.0));
                SetTextColor(dc, colour(if chosen { palette.selected_note } else { palette.note }));
                text_out(dc, &row.note, note, line | DT_RIGHT);
            }
        }
        SelectObject(dc, before_font);
        let _ = GdiFlush();
        // Only the rounded window is seen; the alpha GDI's text cleared is set again
        if let Some(mut canvas) = Canvas::new(pixels, width as usize, height as usize) {
            canvas.clip(&window_shape);
        }

        let blend = BLENDFUNCTION {
            BlendOp: AC_SRC_OVER as u8,
            BlendFlags: 0,
            SourceConstantAlpha: 255,
            AlphaFormat: AC_SRC_ALPHA as u8,
        };
        let shown = UpdateLayeredWindow(
            window,
            None,
            Some(&POINT { x: rect.left, y: rect.top }),
            Some(&SIZE { cx: width, cy: height }),
            Some(dc),
            Some(&POINT { x: 0, y: 0 }),
            COLORREF(0),
            Some(&blend),
            ULW_ALPHA,
        )
        .is_ok();
        SelectObject(dc, before_bitmap);
        let _ = DeleteObject(HGDIOBJ(bitmap.0));
        let _ = DeleteDC(dc);
        shown
    }
}

/// One line of text in `rect`, centered on it from top to bottom
fn text_out(dc: HDC, text: &[u16], rect: Rect, format: DRAW_TEXT_FORMAT) {
    if text.is_empty() {
        return;
    }
    let mut units = text.to_vec();
    let mut rect = win32_rect(rect);
    unsafe {
        DrawTextW(dc, &mut units, &mut rect, format);
    }
}

fn register() {
    static REGISTERED: AtomicBool = AtomicBool::new(false);
    if REGISTERED.swap(true, Ordering::SeqCst) {
        return;
    }
    let class = WNDCLASSEXW {
        cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
        lpfnWndProc: Some(procedure),
        hInstance: HINSTANCE(globals::module().0),
        lpszClassName: CLASS,
        ..Default::default()
    };
    // Already there from an earlier load of this DLL at the same place: the same procedure
    unsafe { RegisterClassExW(&class) };
}

extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        // Clicked: the app keeps the focus
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}
