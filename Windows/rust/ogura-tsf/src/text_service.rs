//! The text service: TSF activates it in each GUI thread of an app, and gives it the keys.
//!
//! Each key goes to the server first (in OnTestKeyDown, which decides whether the text service takes the key); the
//! answer is kept and shown in OnKeyDown, which follows for a key taken. A key the server does not take, but that
//! committed text first, is taken too, and given back to the app by OnKeyDown (not eaten). Some apps call OnKeyDown
//! alone (Notepad of Windows 11 does): the key goes to the server there.
//!
//! Between keys the server sends updates of its own (the conversion made in the background). The connection's reader
//! keeps them and posts to the text service's message window; from there an asynchronous edit session shows the last
//! one, if the composition of its input is still open (an update for a composition that has ended is dropped).
//!
//! When the view has candidates, the candidate window shows them below the clause being converted.
//!
//! The class factory and the structure of activation and the key sink are adapted from azooKey-Windows
//! crates/client/src/tsf/factory.rs, text_input_proccesor.rs and key_event_sink.rs (MIT, Copyright (c) 2026 fkunn1326).

use std::cell::{Cell, RefCell};
use std::collections::{BTreeSet, HashMap};
use std::ffi::c_void;
use std::rc::Rc;
use std::sync::atomic::Ordering;
use std::sync::Arc;

use ogura_candidates::{focused_clause, spans, Content};
use ogura_keys::presses::Presses;
use ogura_keys::Translation;
use ogura_protocol::{Kind, Mode, Reply, Request, Style, View};
use windows::core::{implement, IUnknownImpl, Interface, Ref, Result, BOOL, GUID};
use windows::Win32::Foundation::{CLASS_E_NOAGGREGATION, E_INVALIDARG, E_POINTER, LPARAM, RECT, WPARAM};
use windows::Win32::System::Com::{CoCreateInstance, IClassFactory, IClassFactory_Impl, CLSCTX_INPROC_SERVER};
use windows::Win32::UI::TextServices::{
    CLSID_TF_CategoryMgr, IEnumTfDisplayAttributeInfo, ITfCategoryMgr, ITfCompartmentEventSink,
    ITfCompartmentEventSink_Impl, ITfComposition, ITfCompositionSink, ITfCompositionSink_Impl, ITfContext, ITfDisplayAttributeInfo, ITfDisplayAttributeProvider,
    ITfDisplayAttributeProvider_Impl, ITfDocumentMgr, ITfKeyEventSink, ITfKeyEventSink_Impl, ITfKeystrokeMgr,
    ITfSource, ITfTextInputProcessor, ITfTextInputProcessorEx, ITfTextInputProcessorEx_Impl,
    ITfTextInputProcessor_Impl, ITfThreadMgr, ITfThreadMgrEventSink, ITfThreadMgrEventSink_Impl,
};

use crate::candidate_window::{self, CandidateWindow};
use crate::composition::{self, Change};
use crate::connection::{Connection, Shared};
use crate::globals::{ObjectCount, GUID_DISPLAY_ATTRIBUTE_FOCUSED, GUID_DISPLAY_ATTRIBUTE_INPUT, LOCKS};
use crate::message_window::{self, MessageWindow};
use crate::mode::{self, OpenClose};
use crate::mode_button;
use crate::{display_attribute, edit_session, key_log, keyboard};

// MARK: - Class factory

#[implement(IClassFactory)]
pub struct ClassFactory;

impl IClassFactory_Impl for ClassFactory_Impl {
    fn CreateInstance(&self, outer: Ref<windows::core::IUnknown>, iid: *const GUID, object: *mut *mut c_void) -> Result<()> {
        if object.is_null() || iid.is_null() {
            return Err(E_POINTER.into());
        }
        unsafe { *object = std::ptr::null_mut() };
        if outer.is_some() {
            return Err(CLASS_E_NOAGGREGATION.into());
        }
        let service: ITfTextInputProcessorEx = TextService::new().into();
        unsafe { service.query(iid, object).ok() }
    }

    fn LockServer(&self, lock: BOOL) -> Result<()> {
        if lock.as_bool() {
            LOCKS.fetch_add(1, Ordering::SeqCst);
        } else {
            LOCKS.fetch_sub(1, Ordering::SeqCst);
        }
        Ok(())
    }
}

// MARK: - Text service

#[derive(Default)]
struct State {
    thread_mgr: Option<ITfThreadMgr>,
    client_id: u32,
    thread_mgr_cookie: Option<u32>,
    /// The display attributes' atoms: the text being typed, the clause being converted
    attribute: Option<u32>,
    focused_attribute: Option<u32>,
    connection: Connection,
    /// The inputs the server has heard of on this connection
    inputs: BTreeSet<String>,
    /// Where the open composition is, and the input it belongs to
    composing_in: Option<(ITfContext, String)>,
    /// A key's input and answer, kept from OnTestKeyDown for the OnKeyDown of the same press (`ogura_keys::presses`)
    pending: Presses<(String, Reply)>,
    /// Where the reader posts when updates came
    messages: Option<MessageWindow>,
    candidates: Option<CandidateWindow>,
    /// Where the candidate window went last, for when the app cannot say where the clause is
    anchor: Option<RECT>,
    /// The thread's open/close compartment (the taskbar's あ and A), and the mode the server last showed for each input
    open_close: Option<OpenClose>,
    modes: HashMap<String, Mode>,
    /// The taskbar's あ or A
    mode_button: Option<mode_button::Added>,
}

#[implement(
    ITfTextInputProcessorEx,
    ITfTextInputProcessor,
    ITfKeyEventSink,
    ITfThreadMgrEventSink,
    ITfCompositionSink,
    ITfDisplayAttributeProvider,
    ITfCompartmentEventSink
)]
pub struct TextService {
    state: RefCell<State>,
    /// The text service is setting the open/close compartment itself: its own change is not told to the server
    writing_mode: Cell<bool>,
    /// The composition open in the app, shared with the edit sessions that change it
    composition: Rc<RefCell<Option<ITfComposition>>>,
    /// The connection's updates, outside `state`: looked at whatever else holds it
    shared: Arc<Shared>,
    _count: ObjectCount,
}

impl TextService {
    fn new() -> Self {
        let state = State::default();
        let shared = Arc::clone(state.connection.shared());
        Self {
            state: RefCell::new(state),
            writing_mode: Cell::new(false),
            composition: Rc::new(RefCell::new(None)),
            shared,
            _count: ObjectCount::new(),
        }
    }
}

/// The server's name for an input: the TSF context, which lives as long as the text field's document
fn input_of(context: &ITfContext) -> String {
    format!("{:x}", context.as_raw() as usize)
}

impl TextService_Impl {
    /// Sends a key to the server. None: the key is the app's, without the server
    fn ask(&self, context: &ITfContext, wparam: WPARAM, lparam: LPARAM) -> Option<(String, Reply)> {
        let Translation::Send(key) = ogura_keys::translate(&keyboard::read(wparam, lparam)) else {
            key_log::line(|| format!("key {} not-for-input open={:?}", key_log::key(wparam.0, lparam.0), self.open()));
            return None;
        };
        let wanted = mode::mode_of(self.open());
        let mut state = self.state.try_borrow_mut().ok()?;
        if !state.connection.ensure() {
            // No server: typing goes on without the input method, as on Linux
            state.inputs.clear();
            state.modes.clear();
            return None;
        }
        let input = input_of(context);
        // The compartment was changed while the server was not told (another input had the keys, or the server is new
        // to this input): the server's mode first
        let mut earlier: Vec<String> = Vec::new();
        if state.modes.get(&input).copied().unwrap_or(Mode::Japanese) != wanted {
            let reply = state.connection.request(|id| Request::mode(id, input.clone(), wanted));
            key_log::line(|| format!("mode {input} {wanted:?} before the key: {}", describe(reply.as_ref())));
            if let Some(reply) = reply.filter(|reply| reply.error.is_none()) {
                earlier.extend(reply.commits.into_iter().flatten());
                state.modes.insert(input.clone(), reply.view.as_ref().map_or(wanted, |view| view.mode));
            }
        }
        let reply = state.connection.request(|id| Request::key(id, input.clone(), key, None));
        key_log::line(|| {
            format!(
                "key {} symbol=0x{:X} modifiers=0x{:X} open={:?} -> {}",
                key_log::key(wparam.0, lparam.0),
                key.symbol,
                key.modifiers,
                mode::is_open_value(state.open_close.as_ref()),
                describe(reply.as_ref())
            )
        });
        let Some(mut reply) = reply.filter(|reply| reply.error.is_none()) else {
            state.inputs.clear();
            state.modes.clear();
            return None;
        };
        if !earlier.is_empty() {
            earlier.extend(reply.commits.take().into_iter().flatten());
            reply.commits = Some(earlier);
        }
        state.inputs.insert(input.clone());
        drop(state);
        if let Some(view) = reply.view.as_ref() {
            self.follow_mode(&input, view.mode);
        }
        Some((input, reply))
    }

    /// Whether the thread's open/close compartment is open (None: nothing has set it)
    fn open(&self) -> Option<bool> {
        self.state.try_borrow().ok().and_then(|state| mode::is_open_value(state.open_close.as_ref()))
    }

    /// The server shows `mode` for `input`: the compartment is set to it when it says otherwise
    fn follow_mode(&self, input: &str, shown: Mode) {
        let Ok(mut state) = self.state.try_borrow_mut() else {
            return;
        };
        state.modes.insert(input.to_string(), shown);
        let client_id = state.client_id;
        let Some(compartment) = state.open_close.as_ref().map(|open_close| open_close.compartment().clone()) else {
            return;
        };
        drop(state);
        let open = mode::is_open(&compartment);
        if open == Some(mode::is_open_mode(shown)) {
            return;
        }
        self.writing_mode.set(true);
        let result = mode::set_open(&compartment, client_id, mode::is_open_mode(shown));
        self.writing_mode.set(false);
        key_log::line(|| format!("open-close set {} for {input} ({shown:?}, was {open:?}): {result:?}", mode::is_open_mode(shown)));
    }

    /// Someone else changed the open/close compartment (the system, the user at the taskbar, the app): the server is
    /// told for the input that has the focus, if it knows that input and shows another mode
    fn open_close_changed(&self) {
        let open = self.open();
        let wanted = mode::mode_of(open);
        let Ok(state) = self.state.try_borrow() else {
            key_log::line(|| format!("open-close changed to {open:?} while busy"));
            return;
        };
        let context = state
            .thread_mgr
            .as_ref()
            .and_then(|thread_mgr| unsafe { thread_mgr.GetFocus() }.ok())
            .and_then(|document| unsafe { document.GetTop() }.ok());
        let Some(context) = context else {
            key_log::line(|| format!("open-close changed to {open:?}, no focused input"));
            return;
        };
        let input = input_of(&context);
        let shown = state.modes.get(&input).copied().unwrap_or(Mode::Japanese);
        let known = state.inputs.contains(&input);
        drop(state);
        key_log::line(|| format!("open-close changed to {open:?} for {input} (server shows {shown:?}, known {known})"));
        if !known || shown == wanted {
            // Told before its next key, if it ever has one (ask)
            return;
        }
        let reply = {
            let Ok(mut state) = self.state.try_borrow_mut() else {
                return;
            };
            if !state.connection.is_connected() {
                return;
            }
            let reply = state.connection.request(|id| Request::mode(id, input.clone(), wanted));
            match reply.filter(|reply| reply.error.is_none()) {
                Some(reply) => {
                    state.modes.insert(input.clone(), reply.view.as_ref().map_or(wanted, |view| view.mode));
                    reply
                }
                None => {
                    state.inputs.clear();
                    state.modes.clear();
                    return;
                }
            }
        };
        let _ = self.show(&context, &input, reply);
    }

    /// Puts what a reply says into the app: the commits, then the text being typed (in an edit session now, the key's)
    fn show(&self, context: &ITfContext, input: &str, reply: Reply) -> Result<()> {
        if reply.view.is_none() && reply.commits.iter().flatten().all(String::is_empty) {
            return Ok(());
        }
        let Ok(client_id) = self.state.try_borrow().map(|state| state.client_id) else {
            return Ok(());
        };
        let service = self.to_object();
        let target = context.clone();
        let input = input.to_string();
        edit_session::run(client_id, context, move |ec| service.render(ec, &target, &input, &reply))
    }

    /// The change a reply makes, with the edit cookie `ec`: the commits, the text being typed with the look of each
    /// clause, and the candidates
    fn render(&self, ec: u32, context: &ITfContext, input: &str, reply: &Reply) -> Result<()> {
        let commit: String = reply.commits.iter().flatten().map(String::as_str).collect();
        let change = match reply.view.as_ref() {
            None if commit.is_empty() => return Ok(()),
            // Commits alone: the text being typed is gone with them
            None => Change { commit, preedit: String::new(), caret: 0, attributes: Vec::new() },
            Some(view) => {
                let (input_atom, focused_atom) =
                    self.state.try_borrow().map_or((None, None), |state| (state.attribute, state.focused_attribute));
                let preedit = view.text();
                let caret = preedit.chars().take(view.cursor.max(0) as usize).map(char::len_utf16).sum();
                let attributes = spans(&view.preedit)
                    .into_iter()
                    .filter(|(span, _)| span.length > 0)
                    .filter_map(|(span, style)| {
                        let atom = if style == Style::Focused { focused_atom.or(input_atom) } else { input_atom };
                        atom.map(|atom| (span.start, span.length, atom))
                    })
                    .collect();
                Change { commit, preedit, caret, attributes }
            }
        };
        if let Some(view) = reply.view.as_ref() {
            self.follow_mode(input, view.mode);
        }
        let sink: ITfCompositionSink = self.to_object().to_interface();
        let open = self.composition.borrow_mut().take();
        let after = composition::apply(ec, context, &sink, open, &change)?;
        *self.composition.borrow_mut() = after.clone();
        if let Ok(mut state) = self.state.try_borrow_mut() {
            state.composing_in = after.is_some().then(|| (context.clone(), input.to_string()));
        }
        match (reply.view.as_ref().and_then(Content::of), reply.view.as_ref(), after) {
            (Some(content), Some(view), Some(open)) => match self.anchor(ec, context, &open, view) {
                Some(anchor) => self.show_candidates(&content, anchor),
                None => self.show_candidates_later(context, content, view.clone()),
            },
            _ => self.hide_candidates(),
        }
        Ok(())
    }

    /// Where the clause being converted is (the whole text being typed when none is), in physical screen pixels
    fn anchor(&self, ec: u32, context: &ITfContext, open: &ITfComposition, view: &View) -> Option<RECT> {
        let range = unsafe { open.GetRange() }.ok()?;
        let clause = focused_clause(&view.preedit).and_then(|span| composition::piece(ec, &range, span.start, span.length).ok());
        let (rect, window) = clause
            .and_then(|clause| composition::screen_rect(ec, context, &clause))
            .or_else(|| composition::screen_rect(ec, context, &range))?;
        Some(candidate_window::physical(rect, window))
    }

    fn show_candidates(&self, content: &Content, anchor: RECT) {
        let Ok(mut state) = self.state.try_borrow_mut() else {
            return;
        };
        state.anchor = Some(anchor);
        if state.candidates.is_none() {
            state.candidates = CandidateWindow::new();
        }
        if let Some(window) = state.candidates.as_ref() {
            window.show(content, anchor);
        }
    }

    /// The app has not laid the text out yet: asked again once it can be, else where the window was last
    fn show_candidates_later(&self, context: &ITfContext, content: Content, view: View) {
        let Ok(client_id) = self.state.try_borrow().map(|state| state.client_id) else {
            return;
        };
        let service = self.to_object();
        let target = context.clone();
        let asked = edit_session::run_later(client_id, context, move |ec| {
            let open = service.composition.borrow().clone();
            let anchor = open
                .and_then(|open| service.anchor(ec, &target, &open, &view))
                .or_else(|| service.state.try_borrow().ok().and_then(|state| state.anchor));
            if let Some(anchor) = anchor {
                service.show_candidates(&content, anchor);
            }
            Ok(())
        });
        if asked.is_err() {
            self.hide_candidates();
        }
    }

    fn hide_candidates(&self) {
        if let Ok(state) = self.state.try_borrow() {
            if let Some(window) = state.candidates.as_ref() {
                window.hide();
            }
        }
    }

    /// The reader posted: updates came. Each input's last one is shown in an edit session of its own, after this, if
    /// its composition is open; else it is dropped
    fn updates_arrived(&self) {
        self.shared.seen();
        let Ok(state) = self.state.try_borrow() else {
            // Busy: looked at again from the message loop
            self.shared.tell();
            return;
        };
        let composing = state.composing_in.clone();
        let client_id = state.client_id;
        drop(state);
        let inputs: Vec<String> = self.shared.updates().inputs().map(str::to_owned).collect();
        for input in inputs {
            match &composing {
                Some((context, composing_input)) if *composing_input == input => {
                    let service = self.to_object();
                    let target = context.clone();
                    let asked = edit_session::run_later(client_id, context, move |ec| service.show_updates(ec, &target, &input));
                    if asked.is_err() {
                        self.shared.tell();
                    }
                }
                _ => {
                    self.shared.updates().take(&input);
                }
            }
        }
    }

    /// Shows what the updates of `input` left, in an edit session: when its composition is still the one open
    fn show_updates(&self, ec: u32, context: &ITfContext, input: &str) -> Result<()> {
        let open = self.composition.borrow().is_some();
        let current = self.state.try_borrow().ok().and_then(|state| state.composing_in.clone());
        let Some(pending) = self.shared.updates().take(input) else {
            return Ok(());
        };
        match current {
            Some((composing, composing_input)) if open && composing_input == input && composing.as_raw() == context.as_raw() => {
                self.render(ec, context, input, &pending.into_reply(input.to_string()))
            }
            // The composition ended meanwhile: dropped
            _ => Ok(()),
        }
    }

    /// Ends the open composition, its text left in the app, and tells the server that what it showed is committed (its
    /// commits are not put in again)
    fn finish_composition(&self) {
        self.hide_candidates();
        let Some((context, input)) = self.state.borrow_mut().composing_in.take() else {
            return;
        };
        if let Some(open) = self.composition.borrow_mut().take() {
            let client_id = self.state.borrow().client_id;
            let target = context.clone();
            let _ = edit_session::run(client_id, &context, move |ec| composition::end(ec, &target, &open));
        }
        if let Ok(mut state) = self.state.try_borrow_mut() {
            if state.connection.is_connected() {
                let _ = state.connection.request(|id| Request::new(id, Kind::FocusOut, Some(input)));
            }
        }
    }
}

impl ITfTextInputProcessor_Impl for TextService_Impl {
    fn Activate(&self, thread_mgr: Ref<ITfThreadMgr>, client_id: u32) -> Result<()> {
        let Some(thread_mgr) = thread_mgr.cloned() else {
            return Err(E_INVALIDARG.into());
        };
        key_log::line(|| format!("activate start client={client_id}"));
        let key_sink: ITfKeyEventSink = self.to_object().to_interface();
        let thread_sink: ITfThreadMgrEventSink = self.to_object().to_interface();
        let mut state = self.state.borrow_mut();
        state.client_id = client_id;
        state.thread_mgr = Some(thread_mgr.clone());
        unsafe {
            thread_mgr.cast::<ITfKeystrokeMgr>()?.AdviseKeyEventSink(client_id, &key_sink, true)?;
            state.thread_mgr_cookie = thread_mgr.cast::<ITfSource>()?.AdviseSink(&ITfThreadMgrEventSink::IID, &thread_sink).ok();
            if let Ok(categories) = CoCreateInstance::<_, ITfCategoryMgr>(&CLSID_TF_CategoryMgr, None, CLSCTX_INPROC_SERVER) {
                state.attribute = categories.RegisterGUID(&GUID_DISPLAY_ATTRIBUTE_INPUT).ok();
                state.focused_attribute = categories.RegisterGUID(&GUID_DISPLAY_ATTRIBUTE_FOCUSED).ok();
            }
        }
        // Told of updates in this thread, by the window's message
        let service = self.to_object();
        state.messages = MessageWindow::new(move || service.updates_arrived());
        state.connection.tell_updates_to(state.messages.as_ref().map(|window| (window.window(), message_window::UPDATES)));
        // Connected before the first key; a server that does not run is started. Without one the keys are the app's
        let _ = state.connection.ensure_starting_server();
        // The open/close compartment: a thread where nothing set it yet starts open, as the server starts each input
        // in Japanese
        let compartment_sink: ITfCompartmentEventSink = self.to_object().to_interface();
        state.open_close = OpenClose::new(&thread_mgr, &compartment_sink).ok();
        let compartment = state.open_close.as_ref().map(|open_close| open_close.compartment().clone());
        drop(state);
        if let Some(compartment) = compartment {
            let open = mode::is_open(&compartment);
            key_log::line(|| format!("activate client={client_id} open={open:?}"));
            if open.is_none() {
                self.writing_mode.set(true);
                let _ = mode::set_open(&compartment, client_id, true);
                self.writing_mode.set(false);
            }
            let button = mode_button::Added::new(&thread_mgr, &compartment, client_id);
            key_log::line(|| format!("mode button: {:?}", button.as_ref().err()));
            if let Ok(mut state) = self.state.try_borrow_mut() {
                state.mode_button = button.ok();
            }
        }
        Ok(())
    }

    fn Deactivate(&self) -> Result<()> {
        self.finish_composition();
        let mut state = self.state.borrow_mut();
        let inputs = std::mem::take(&mut state.inputs);
        if state.connection.is_connected() {
            for input in inputs {
                let _ = state.connection.request(|id| Request::new(id, Kind::Close, Some(input)));
            }
        }
        state.connection.tell_updates_to(None);
        state.connection.lose();
        state.modes.clear();
        state.mode_button = None;
        state.open_close = None;
        state.pending.forget();
        state.candidates = None;
        state.anchor = None;
        // Its handler holds the text service: let go here
        let messages = state.messages.take();
        if let Some(thread_mgr) = state.thread_mgr.take() {
            unsafe {
                if let Ok(keystrokes) = thread_mgr.cast::<ITfKeystrokeMgr>() {
                    let _ = keystrokes.UnadviseKeyEventSink(state.client_id);
                }
                if let (Some(cookie), Ok(source)) = (state.thread_mgr_cookie.take(), thread_mgr.cast::<ITfSource>()) {
                    let _ = source.UnadviseSink(cookie);
                }
            }
        }
        state.client_id = 0;
        drop(state);
        drop(messages);
        Ok(())
    }
}

impl ITfTextInputProcessorEx_Impl for TextService_Impl {
    fn ActivateEx(&self, thread_mgr: Ref<ITfThreadMgr>, client_id: u32, _flags: u32) -> Result<()> {
        ITfTextInputProcessor_Impl::Activate(self, thread_mgr, client_id)
    }
}

impl ITfKeyEventSink_Impl for TextService_Impl {
    fn OnSetFocus(&self, _foreground: BOOL) -> Result<()> {
        Ok(())
    }

    fn OnTestKeyDown(&self, context: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        key_log::line(|| format!("test-key-down {}", key_log::key(wparam.0, lparam.0)));
        let Some(context) = context.cloned() else {
            return Ok(false.into());
        };
        let Some((input, reply)) = self.ask(&context, wparam, lparam) else {
            return Ok(false.into());
        };
        let taken = reply.handled == Some(true) || reply.commits.as_ref().is_some_and(|commits| !commits.is_empty());
        if let Ok(mut state) = self.state.try_borrow_mut() {
            if taken {
                state.pending.keep(wparam.0, lparam.0, (input, reply));
            } else {
                state.pending.forget();
            }
        }
        Ok(taken.into())
    }

    fn OnKeyDown(&self, context: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        key_log::line(|| format!("key-down {}", key_log::key(wparam.0, lparam.0)));
        let Some(context) = context.cloned() else {
            return Ok(false.into());
        };
        // The answer kept from the test of this press (used once), or, not tested first (Notepad does not test), asked now
        let kept = self.state.try_borrow_mut().ok().and_then(|mut state| state.pending.take(wparam.0, lparam.0));
        let answered = match kept {
            Some(answer) => Some(answer),
            None => self.ask(&context, wparam, lparam),
        };
        let Some((input, reply)) = answered else {
            return Ok(false.into());
        };
        let handled = reply.handled == Some(true);
        self.show(&context, &input, reply)?;
        Ok(handled.into())
    }

    fn OnTestKeyUp(&self, _context: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        key_log::line(|| format!("test-key-up {} open={:?}", key_log::key(wparam.0, lparam.0), self.open()));
        Ok(false.into())
    }

    fn OnKeyUp(&self, _context: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        key_log::line(|| format!("key-up {} open={:?}", key_log::key(wparam.0, lparam.0), self.open()));
        Ok(false.into())
    }

    fn OnPreservedKey(&self, _context: Ref<ITfContext>, guid: *const GUID) -> Result<BOOL> {
        key_log::line(|| format!("preserved-key {:?}", (!guid.is_null()).then(|| unsafe { *guid })));
        Ok(false.into())
    }
}

impl ITfThreadMgrEventSink_Impl for TextService_Impl {
    fn OnInitDocumentMgr(&self, _document: Ref<ITfDocumentMgr>) -> Result<()> {
        Ok(())
    }

    fn OnUninitDocumentMgr(&self, _document: Ref<ITfDocumentMgr>) -> Result<()> {
        Ok(())
    }

    /// Another text field has the focus: what is being typed stays where it was, committed
    fn OnSetFocus(&self, _focus: Ref<ITfDocumentMgr>, _previous: Ref<ITfDocumentMgr>) -> Result<()> {
        self.finish_composition();
        Ok(())
    }

    fn OnPushContext(&self, _context: Ref<ITfContext>) -> Result<()> {
        Ok(())
    }

    fn OnPopContext(&self, _context: Ref<ITfContext>) -> Result<()> {
        Ok(())
    }
}

impl ITfCompositionSink_Impl for TextService_Impl {
    /// The app ended the composition (a click elsewhere, say): its text is the app's now, and the server is told
    fn OnCompositionTerminated(&self, _ec: u32, _composition: Ref<ITfComposition>) -> Result<()> {
        *self.composition.borrow_mut() = None;
        self.hide_candidates();
        let composing = self.state.try_borrow_mut().ok().and_then(|mut state| state.composing_in.take());
        if let (Some((_, input)), Ok(mut state)) = (composing, self.state.try_borrow_mut()) {
            if state.connection.is_connected() {
                let _ = state.connection.request(|id| Request::new(id, Kind::Commit, Some(input)));
            }
        }
        Ok(())
    }
}

impl ITfDisplayAttributeProvider_Impl for TextService_Impl {
    fn EnumDisplayAttributeInfo(&self) -> Result<IEnumTfDisplayAttributeInfo> {
        Ok(display_attribute::enumeration())
    }

    fn GetDisplayAttributeInfo(&self, guid: *const GUID) -> Result<ITfDisplayAttributeInfo> {
        if guid.is_null() {
            return Err(E_INVALIDARG.into());
        }
        display_attribute::info(unsafe { &*guid }).ok_or_else(|| E_INVALIDARG.into())
    }
}

impl ITfCompartmentEventSink_Impl for TextService_Impl {
    fn OnChange(&self, guid: *const GUID) -> Result<()> {
        if guid.is_null() || unsafe { *guid } != mode::OPEN_CLOSE {
            return Ok(());
        }
        if let Ok(state) = self.state.try_borrow() {
            if let Some(button) = state.mode_button.as_ref() {
                button.update();
            }
        }
        if !self.writing_mode.get() {
            self.open_close_changed();
        }
        Ok(())
    }
}

/// A reply as the key log shows it
fn describe(reply: Option<&Reply>) -> String {
    let Some(reply) = reply else {
        return "no answer".to_string();
    };
    if let Some(error) = reply.error.as_ref() {
        return format!("error {error}");
    }
    // Lengths, not the text: the log is for which keys arrive and what they do, and users send it to us
    let view = reply.view.as_ref();
    format!(
        "handled={:?} commits={:?} preedit={:?} candidates={} mode={:?}",
        reply.handled,
        reply.commits.as_ref().map(|commits| commits.iter().map(|commit| commit.chars().count()).collect::<Vec<_>>()),
        view.map(|view| view.text().chars().count()),
        view.map_or(0, |view| view.candidates.len()),
        view.map(|view| view.mode)
    )
}
