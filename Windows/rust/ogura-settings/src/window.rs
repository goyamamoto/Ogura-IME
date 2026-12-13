//! The window: a switch or a choice per setting, labelled as the Linux front ends label them in Japanese
//! (Linux/ibus/po/ja.po), in their order, then 変換・無変換; OK, キャンセル and 適用 as in Windows' dialogs. One
//! window at a time: a second start brings the first to the front. Per-monitor DPI aware (the manifest), laid out again
//! when it moves to a monitor of another scaling.

use std::cell::RefCell;
use std::sync::mpsc;
use std::time::Duration;

use ogura_protocol::{frame, HenkanKeys, KeyStyle, Learning, MessageReader, Model, Punctuation, Request, Settings};
use windows::core::{w, HSTRING, PCWSTR};
use windows::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, GENERIC_READ, GENERIC_WRITE, HINSTANCE, HWND, LPARAM, LRESULT, RECT,
    WPARAM,
};
use windows::Win32::Graphics::Gdi::{
    CreateFontIndirectW, DeleteObject, GetMonitorInfoW, MonitorFromWindow, COLOR_BTNFACE, HFONT, HGDIOBJ, MONITORINFO,
    MONITOR_DEFAULTTONEAREST,
};
use windows::Win32::Storage::FileSystem::{
    CreateFileW, ReadFile, WriteFile, FILE_FLAGS_AND_ATTRIBUTES, FILE_SHARE_NONE, OPEN_EXISTING, SECURITY_IDENTIFICATION,
    SECURITY_SQOS_PRESENT,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::Input::KeyboardAndMouse::EnableWindow;
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForWindow, SystemParametersInfoForDpi};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, FindWindowW, GetMessageW,
    IsDialogMessageW, LoadCursorW, PostQuitMessage, RegisterClassExW, SendMessageW, SetForegroundWindow,
    GetWindowRect, SetWindowPos, ShowWindow, TranslateMessage, BM_GETCHECK, BM_SETCHECK, BN_CLICKED, BS_AUTOCHECKBOX,
    BS_DEFPUSHBUTTON, BS_PUSHBUTTON, CBN_SELCHANGE, CBS_DROPDOWNLIST, CB_ADDSTRING, CB_GETCURSEL, CB_SETCURSEL,
    CW_USEDEFAULT, HMENU, IDCANCEL, IDC_ARROW, IDOK, MSG, NONCLIENTMETRICSW,
    SPI_GETNONCLIENTMETRICS, SWP_NOACTIVATE, SWP_NOSIZE, SWP_NOZORDER, SW_RESTORE, SW_SHOW, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS,
    WINDOW_EX_STYLE, WINDOW_STYLE, WM_CLOSE, WM_COMMAND, WM_DESTROY, WM_DPICHANGED, WM_SETFONT, WNDCLASSEXW, WS_CAPTION,
    WS_CHILD, WS_EX_DLGMODALFRAME, WS_GROUP, WS_MINIMIZEBOX, WS_OVERLAPPED, WS_SYSMENU, WS_TABSTOP, WS_VISIBLE, WS_VSCROLL,
};

const CLASS: PCWSTR = w!("Ogura.Settings");
const TITLE: &str = "Ogura の設定";
/// The one window's lock (a second start finds it and brings the window to the front)
const MUTEX: PCWSTR = w!("Local\\Ogura.Settings");
/// 適用
const APPLY: i32 = 3;
/// The settings' controls: FIRST_CONTROL + their row
const FIRST_CONTROL: i32 = 100;

/// One row of the window
enum Row {
    /// A check box, its text the setting's
    Switch { label: &'static str, get: fn(&Settings) -> bool, set: fn(&mut Settings, bool) },
    /// A label and a list of choices
    Choice { label: &'static str, choices: &'static [&'static str], get: fn(&Settings) -> usize, set: fn(&mut Settings, usize) },
}

/// In the Linux front ends' order (Linux/ibus/src/settings.cpp) and words (Linux/ibus/po/ja.po), then 変換・無変換
const ROWS: [Row; 8] = [
    Row::Switch {
        label: "打つそばから変換して表示する（ライブ変換）",
        get: |s| s.live_conversion.unwrap_or(true),
        set: |s, on| s.live_conversion = Some(on),
    },
    Row::Switch {
        label: "スペースを半角で入れる",
        get: |s| s.half_width_space.unwrap_or(false),
        set: |s, on| s.half_width_space = Some(on),
    },
    Row::Switch {
        label: "記号を半角で入れる",
        get: |s| s.half_width_symbols.unwrap_or(false),
        set: |s, on| s.half_width_symbols = Some(on),
    },
    Row::Choice {
        label: "キー操作",
        choices: &["MS-IME", "macOS 標準"],
        get: |s| usize::from(s.keys == Some(KeyStyle::MacOs)),
        set: |s, index| s.keys = Some(if index == 1 { KeyStyle::MacOs } else { KeyStyle::MsIme }),
    },
    Row::Choice {
        label: "句読点",
        choices: &["、と。", "，と。", "、と．", "，と．"],
        get: |s| match s.punctuation {
            Some(Punctuation::CommaKuten) => 1,
            Some(Punctuation::ToutenPeriod) => 2,
            Some(Punctuation::Western) => 3,
            _ => 0,
        },
        set: |s, index| {
            s.punctuation = Some([Punctuation::Japanese, Punctuation::CommaKuten, Punctuation::ToutenPeriod, Punctuation::Western][index.min(3)])
        },
    },
    Row::Choice {
        label: "学習",
        choices: &["学習する", "新しくは学習しない", "学習を使わない"],
        get: |s| match s.learning {
            Some(Learning::OnlyOutput) => 1,
            Some(Learning::Nothing) => 2,
            _ => 0,
        },
        set: |s, index| s.learning = Some([Learning::InputAndOutput, Learning::OnlyOutput, Learning::Nothing][index.min(2)]),
    },
    Row::Choice {
        label: "変換のモデル",
        choices: &["genmai（正確さ優先）", "zenz-v3.2-small（速さ優先）"],
        get: |s| usize::from(s.model == Some(Model::Zenz)),
        set: |s, index| s.model = Some(if index == 1 { Model::Zenz } else { Model::Genmai }),
    },
    Row::Choice {
        label: "変換キー・無変換キー",
        choices: &["変換キーで変換、無変換キーでカタカナ", "変換キーでひらがな、無変換キーで英数"],
        get: |s| usize::from(s.henkan_keys == Some(HenkanKeys::SwitchMode)),
        set: |s, index| s.henkan_keys = Some(if index == 1 { HenkanKeys::SwitchMode } else { HenkanKeys::Convert }),
    },
];

/// The layout, in pixels at 96 dots per inch
const MARGIN: i32 = 16;
const ROW_HEIGHT: i32 = 32;
const CONTROL_HEIGHT: i32 = 24;
const LABEL_WIDTH: i32 = 150;
const CHOICE_WIDTH: i32 = 290;
const BUTTON_WIDTH: i32 = 88;
const BUTTON_HEIGHT: i32 = 26;
const BUTTON_GAP: i32 = 8;
const BEFORE_BUTTONS: i32 = 12;

fn scale(length: i32, dpi: u32) -> i32 {
    (length * dpi as i32 + 48) / 96
}

fn client_size(dpi: u32) -> (i32, i32) {
    let width = MARGIN + LABEL_WIDTH + CHOICE_WIDTH + MARGIN;
    let height = MARGIN + ROWS.len() as i32 * ROW_HEIGHT + BEFORE_BUTTONS + BUTTON_HEIGHT + MARGIN;
    (scale(width, dpi), scale(height, dpi))
}

struct State {
    font: Option<HFONT>,
    /// The settings' controls, a row each
    controls: Vec<HWND>,
    labels: Vec<Option<HWND>>,
    buttons: [HWND; 3],
}

thread_local! {
    static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
}

pub fn run() {
    // One window: a second start brings the first to the front
    let mutex = unsafe { CreateMutexW(None, false, MUTEX) };
    if mutex.is_ok() && unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
        if let Ok(window) = unsafe { FindWindowW(CLASS, PCWSTR::null()) } {
            unsafe {
                let _ = ShowWindow(window, SW_RESTORE);
                let _ = SetForegroundWindow(window);
            }
        }
        return;
    }
    let instance: HINSTANCE = unsafe { GetModuleHandleW(None) }.map(Into::into).unwrap_or_default();
    let class = WNDCLASSEXW {
        cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
        lpfnWndProc: Some(procedure),
        hInstance: instance,
        hCursor: unsafe { LoadCursorW(None, IDC_ARROW) }.unwrap_or_default(),
        hbrBackground: windows::Win32::Graphics::Gdi::HBRUSH((COLOR_BTNFACE.0 + 1) as usize as *mut _),
        lpszClassName: CLASS,
        ..Default::default()
    };
    unsafe { RegisterClassExW(&class) };
    let style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    let Ok(window) = (unsafe {
        CreateWindowExW(WS_EX_DLGMODALFRAME, CLASS, &HSTRING::from(TITLE), style, CW_USEDEFAULT, CW_USEDEFAULT, 400, 300, None, None, Some(instance), None)
    }) else {
        return;
    };
    let dpi = unsafe { GetDpiForWindow(window) }.max(96);
    create_controls(window, instance, dpi);
    show(window, &ogura_store::in_effect(&ogura_store::registry::load()));
    lay_out(window, dpi, None);
    center(window);
    unsafe {
        let _ = ShowWindow(window, SW_SHOW);
        let _ = SetForegroundWindow(window);
    }
    let mut message = MSG::default();
    while unsafe { GetMessageW(&mut message, None, 0, 0) }.as_bool() {
        // Tab between the controls, Enter for OK, Escape for Cancel
        if unsafe { IsDialogMessageW(window, &message) }.as_bool() {
            continue;
        }
        unsafe {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
    if let Ok(mutex) = mutex {
        unsafe {
            let _ = CloseHandle(mutex);
        }
    }
}

fn child(window: HWND, instance: HINSTANCE, class: PCWSTR, text: &str, style: WINDOW_STYLE, id: i32) -> HWND {
    unsafe {
        CreateWindowExW(
            WINDOW_EX_STYLE(0),
            class,
            &HSTRING::from(text),
            WS_CHILD | WS_VISIBLE | style,
            0,
            0,
            10,
            10,
            Some(window),
            Some(HMENU(id as isize as *mut _)),
            Some(instance),
            None,
        )
    }
    .unwrap_or_default()
}

fn create_controls(window: HWND, instance: HINSTANCE, _dpi: u32) {
    let mut controls = Vec::new();
    let mut labels = Vec::new();
    for (index, row) in ROWS.iter().enumerate() {
        let id = FIRST_CONTROL + index as i32;
        match row {
            Row::Switch { label, .. } => {
                labels.push(None);
                controls.push(child(window, instance, w!("BUTTON"), label, WS_TABSTOP | WS_GROUP | WINDOW_STYLE(BS_AUTOCHECKBOX as u32), id));
            }
            Row::Choice { label, choices, .. } => {
                labels.push(Some(child(window, instance, w!("STATIC"), label, WINDOW_STYLE(0), -1)));
                let list = child(window, instance, w!("COMBOBOX"), "", WS_TABSTOP | WS_GROUP | WS_VSCROLL | WINDOW_STYLE(CBS_DROPDOWNLIST as u32), id);
                for choice in *choices {
                    let text = HSTRING::from(*choice);
                    unsafe { SendMessageW(list, CB_ADDSTRING, None, Some(LPARAM(text.as_ptr() as isize))) };
                }
                controls.push(list);
            }
        }
    }
    let buttons = [
        child(window, instance, w!("BUTTON"), "OK", WS_TABSTOP | WS_GROUP | WINDOW_STYLE(BS_DEFPUSHBUTTON as u32), IDOK.0),
        child(window, instance, w!("BUTTON"), "キャンセル", WS_TABSTOP | WINDOW_STYLE(BS_PUSHBUTTON as u32), IDCANCEL.0),
        child(window, instance, w!("BUTTON"), "適用", WS_TABSTOP | WINDOW_STYLE(BS_PUSHBUTTON as u32), APPLY),
    ];
    unsafe {
        let _ = EnableWindow(buttons[2], false);
    }
    STATE.with(|state| *state.borrow_mut() = Some(State { font: None, controls, labels, buttons }));
}

/// The controls set to `settings`
fn show(_window: HWND, settings: &Settings) {
    STATE.with(|state| {
        let state = state.borrow();
        let Some(state) = state.as_ref() else {
            return;
        };
        for (row, control) in ROWS.iter().zip(&state.controls) {
            unsafe {
                match row {
                    Row::Switch { get, .. } => {
                        SendMessageW(*control, BM_SETCHECK, Some(WPARAM(usize::from(get(settings)))), None);
                    }
                    Row::Choice { get, .. } => {
                        SendMessageW(*control, CB_SETCURSEL, Some(WPARAM(get(settings))), None);
                    }
                }
            }
        }
    });
}

/// The settings the controls show
fn read() -> Settings {
    let mut settings = Settings::default();
    STATE.with(|state| {
        let state = state.borrow();
        let Some(state) = state.as_ref() else {
            return;
        };
        for (row, control) in ROWS.iter().zip(&state.controls) {
            unsafe {
                match row {
                    Row::Switch { set, .. } => set(&mut settings, SendMessageW(*control, BM_GETCHECK, None, None).0 == 1),
                    Row::Choice { set, .. } => {
                        let index = SendMessageW(*control, CB_GETCURSEL, None, None).0;
                        set(&mut settings, usize::try_from(index).unwrap_or(0));
                    }
                }
            }
        }
    });
    settings
}

/// The controls placed for `dpi`, the window sized to them (at `suggested`'s place when Windows suggests one), and the
/// message font of that DPI given to them
fn lay_out(window: HWND, dpi: u32, suggested: Option<&RECT>) {
    let (width, height) = client_size(dpi);
    let mut outer = RECT { left: 0, top: 0, right: width, bottom: height };
    unsafe {
        let _ = AdjustWindowRectExForDpi(&mut outer, WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX, false, WS_EX_DLGMODALFRAME, dpi);
        let (x, y, flags) = match suggested {
            Some(rect) => (rect.left, rect.top, SWP_NOZORDER | SWP_NOACTIVATE),
            None => (0, 0, SWP_NOZORDER | SWP_NOACTIVATE | windows::Win32::UI::WindowsAndMessaging::SWP_NOMOVE),
        };
        let _ = SetWindowPos(window, None, x, y, outer.right - outer.left, outer.bottom - outer.top, flags);
    }
    let font = message_font(dpi);
    STATE.with(|state| {
        let mut state = state.borrow_mut();
        let Some(state) = state.as_mut() else {
            return;
        };
        let s = |length: i32| scale(length, dpi);
        let place = |control: HWND, x: i32, y: i32, w: i32, h: i32| unsafe {
            let _ = SetWindowPos(control, None, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
            if let Some(font) = font {
                SendMessageW(control, WM_SETFONT, Some(WPARAM(font.0 as usize)), Some(LPARAM(1)));
            }
        };
        for (index, (control, label)) in state.controls.iter().zip(&state.labels).enumerate() {
            let top = s(MARGIN + index as i32 * ROW_HEIGHT);
            match label {
                None => place(*control, s(MARGIN), top, s(LABEL_WIDTH + CHOICE_WIDTH), s(CONTROL_HEIGHT)),
                Some(label) => {
                    // The label centred on the list's line
                    place(*label, s(MARGIN), top + s(4), s(LABEL_WIDTH - 8), s(CONTROL_HEIGHT - 4));
                    // A drop-down list's height includes its open list
                    place(*control, s(MARGIN + LABEL_WIDTH), top, s(CHOICE_WIDTH), s(CONTROL_HEIGHT + 120));
                }
            }
        }
        let top = s(MARGIN + ROWS.len() as i32 * ROW_HEIGHT + BEFORE_BUTTONS);
        let mut right = width - s(MARGIN);
        for button in state.buttons.iter().rev() {
            place(*button, right - s(BUTTON_WIDTH), top, s(BUTTON_WIDTH), s(BUTTON_HEIGHT));
            right -= s(BUTTON_WIDTH + BUTTON_GAP);
        }
        if let Some(old) = std::mem::replace(&mut state.font, font) {
            unsafe {
                let _ = DeleteObject(HGDIOBJ(old.0));
            }
        }
    });
}

/// The window in the middle of its monitor's work area, and inside it as far as it fits (its top-left corner first)
fn center(window: HWND) {
    let mut rect = RECT::default();
    let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
    unsafe {
        if GetWindowRect(window, &mut rect).is_err() || !GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &mut info).as_bool() {
            return;
        }
    }
    let work = info.rcWork;
    let (width, height) = (rect.right - rect.left, rect.bottom - rect.top);
    let x = (work.left + (work.right - work.left - width) / 2).max(work.left);
    let y = (work.top + (work.bottom - work.top - height) / 2).max(work.top);
    unsafe {
        let _ = SetWindowPos(window, None, x, y, 0, 0, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE);
    }
}

/// Windows' message font at `dpi`
fn message_font(dpi: u32) -> Option<HFONT> {
    let mut metrics = NONCLIENTMETRICSW { cbSize: std::mem::size_of::<NONCLIENTMETRICSW>() as u32, ..Default::default() };
    unsafe {
        SystemParametersInfoForDpi(
            SPI_GETNONCLIENTMETRICS.0,
            metrics.cbSize,
            Some((&mut metrics as *mut NONCLIENTMETRICSW).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0).0,
            dpi,
        )
        .ok()?;
        let font = CreateFontIndirectW(&metrics.lfMessageFont);
        (!font.is_invalid()).then_some(font)
    }
}

/// Keeps the settings the window shows and tells a running server; 適用 is greyed again
fn apply() {
    let settings = read();
    let _ = ogura_store::registry::save(&settings);
    tell_server(settings);
    STATE.with(|state| {
        if let Some(state) = state.borrow().as_ref() {
            unsafe {
                let _ = EnableWindow(state.buttons[2], false);
            }
        }
    });
}

/// The settings told to the server when one runs (its settings are the whole process's: every app's input has them at
/// its next key). No server: nothing to do, the text service tells the store to the next one. Waited for at most 2 s
fn tell_server(settings: Settings) {
    let (done, finished) = mpsc::channel();
    let _ = std::thread::Builder::new().name("ogura-settings-tell".into()).spawn(move || {
        let _ = done.send(exchange(settings));
    });
    let _ = finished.recv_timeout(Duration::from_secs(2));
}

/// hello and settings to the server's pipe, and their two answers read
fn exchange(settings: Settings) -> Option<()> {
    let name = ogura_store::server::pipe_name()?;
    let pipe = unsafe {
        CreateFileW(
            &HSTRING::from(name),
            (GENERIC_READ | GENERIC_WRITE).0,
            FILE_SHARE_NONE,
            None,
            OPEN_EXISTING,
            FILE_FLAGS_AND_ATTRIBUTES(SECURITY_SQOS_PRESENT.0 | SECURITY_IDENTIFICATION.0),
            None,
        )
    }
    .ok()?;
    let answered = (|| {
        for request in [Request::hello(1), Request::settings(2, settings)] {
            let json = serde_json::to_vec(&request).ok()?;
            unsafe { WriteFile(pipe, Some(&frame(&json)), None, None) }.ok()?;
        }
        let mut reader = MessageReader::new();
        let mut answers = 0;
        let mut buffer = [0u8; 4096];
        while answers < 2 {
            let mut read = 0u32;
            unsafe { ReadFile(pipe, Some(&mut buffer), Some(&mut read), None) }.ok()?;
            if read == 0 {
                return None;
            }
            reader.append(&buffer[..read as usize]);
            while let Ok(Some(_)) = reader.next_message() {
                answers += 1;
            }
        }
        Some(())
    })();
    unsafe {
        let _ = CloseHandle(pipe);
    }
    answered
}

fn changed() {
    STATE.with(|state| {
        if let Some(state) = state.borrow().as_ref() {
            unsafe {
                let _ = EnableWindow(state.buttons[2], true);
            }
        }
    });
}

extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_COMMAND => {
            let id = (wparam.0 & 0xFFFF) as i32;
            let code = ((wparam.0 >> 16) & 0xFFFF) as u32;
            match id {
                _ if id == IDOK.0 => {
                    apply();
                    unsafe {
                        let _ = DestroyWindow(window);
                    }
                }
                _ if id == IDCANCEL.0 => unsafe {
                    let _ = DestroyWindow(window);
                },
                APPLY => apply(),
                _ if id >= FIRST_CONTROL && (code == BN_CLICKED || code == CBN_SELCHANGE) => changed(),
                _ => {}
            }
            LRESULT(0)
        }
        WM_DPICHANGED => {
            let dpi = (wparam.0 & 0xFFFF) as u32;
            let suggested = unsafe { (lparam.0 as *const RECT).as_ref() };
            lay_out(window, dpi, suggested);
            LRESULT(0)
        }
        WM_CLOSE => {
            unsafe {
                let _ = DestroyWindow(window);
            }
            LRESULT(0)
        }
        WM_DESTROY => {
            STATE.with(|state| {
                if let Some(font) = state.borrow_mut().as_mut().and_then(|state| state.font.take()) {
                    unsafe {
                        let _ = DeleteObject(HGDIOBJ(font.0));
                    }
                }
            });
            unsafe { PostQuitMessage(0) };
            LRESULT(0)
        }
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}
