//! A window that only receives messages, in the text service's thread: the connection's reader posts to it when the
//! server sent updates, and the text service shows them from there, outside any key.

use std::sync::atomic::{AtomicBool, Ordering};

use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::{HINSTANCE, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, GetWindowLongPtrW, RegisterClassExW, SetWindowLongPtrW, GWLP_USERDATA,
    HWND_MESSAGE, WINDOW_EX_STYLE, WINDOW_STYLE, WM_APP, WNDCLASSEXW,
};

use crate::globals::{self, ObjectCount};

/// The message the reader posts: updates are waiting
pub const UPDATES: u32 = WM_APP + 1;

const CLASS: PCWSTR = w!("Ogura.TextService.Messages");

type Handler = Box<dyn Fn()>;

pub struct MessageWindow {
    window: HWND,
    /// Called with each `UPDATES`; the window's user data points at it
    handler: *mut Handler,
    _count: ObjectCount,
}

impl MessageWindow {
    pub fn new(handler: impl Fn() + 'static) -> Option<Self> {
        register();
        let window = unsafe {
            CreateWindowExW(
                WINDOW_EX_STYLE(0),
                CLASS,
                PCWSTR::null(),
                WINDOW_STYLE(0),
                0,
                0,
                0,
                0,
                Some(HWND_MESSAGE),
                None,
                Some(HINSTANCE(globals::module().0)),
                None,
            )
        }
        .ok()?;
        let handler: *mut Handler = Box::into_raw(Box::new(Box::new(handler)));
        unsafe { SetWindowLongPtrW(window, GWLP_USERDATA, handler as isize) };
        Some(Self { window, handler, _count: ObjectCount::new() })
    }

    pub fn window(&self) -> HWND {
        self.window
    }
}

impl Drop for MessageWindow {
    fn drop(&mut self) {
        unsafe {
            SetWindowLongPtrW(self.window, GWLP_USERDATA, 0);
            let _ = DestroyWindow(self.window);
            drop(Box::from_raw(self.handler));
        }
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
    if message == UPDATES {
        let handler = unsafe { GetWindowLongPtrW(window, GWLP_USERDATA) } as *const Handler;
        if !handler.is_null() {
            unsafe { (*handler)() };
        }
        return LRESULT(0);
    }
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}
