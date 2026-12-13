//! An edit session that runs a closure: the only way a text service may change the app's text.
//!
//! Adapted from azooKey-Windows crates/client/src/tsf/edit_session.rs (MIT, Copyright (c) 2026 fkunn1326).

use std::cell::RefCell;

use windows::core::{implement, Result};
use windows::Win32::Foundation::E_UNEXPECTED;
use windows::Win32::UI::TextServices::{
    ITfContext, ITfEditSession, ITfEditSession_Impl, TF_ES_ASYNC, TF_ES_ASYNCDONTCARE, TF_ES_READWRITE, TF_ES_SYNC,
};

use crate::globals::ObjectCount;

type Body = Box<dyn FnOnce(u32) -> Result<()>>;

#[implement(ITfEditSession)]
struct EditSession {
    body: RefCell<Option<Body>>,
    _count: ObjectCount,
}

impl ITfEditSession_Impl for EditSession_Impl {
    fn DoEditSession(&self, cookie: u32) -> Result<()> {
        let body = self.body.borrow_mut().take().ok_or(windows::core::Error::from(E_UNEXPECTED))?;
        body(cookie)
    }
}

/// Runs `body` with a read-write edit cookie of `context`: at once when TSF allows it (while a key is handled), else as
/// soon as TSF can
pub fn run(client_id: u32, context: &ITfContext, body: impl FnOnce(u32) -> Result<()> + 'static) -> Result<()> {
    let session = session(body);
    let synchronous = unsafe { context.RequestEditSession(client_id, &session, TF_ES_SYNC | TF_ES_READWRITE) };
    match synchronous {
        // The session ran: its own result
        Ok(result) => result.ok(),
        // Not granted now (TF_E_SYNCHRONOUS and the like): the session is still unused, so it may go asynchronously
        Err(_) => unsafe { context.RequestEditSession(client_id, &session, TF_ES_ASYNCDONTCARE | TF_ES_READWRITE) }.map(|_| ()),
    }
}

/// Runs `body` with a read-write edit cookie of `context` when TSF can, after this call returns: for what comes between
/// keys, when no key is being handled
pub fn run_later(client_id: u32, context: &ITfContext, body: impl FnOnce(u32) -> Result<()> + 'static) -> Result<()> {
    let session = session(body);
    unsafe { context.RequestEditSession(client_id, &session, TF_ES_ASYNC | TF_ES_READWRITE) }.map(|_| ())
}

fn session(body: impl FnOnce(u32) -> Result<()> + 'static) -> ITfEditSession {
    EditSession { body: RefCell::new(Some(Box::new(body))), _count: ObjectCount::new() }.into()
}
