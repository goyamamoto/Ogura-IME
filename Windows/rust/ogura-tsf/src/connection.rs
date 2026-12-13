//! The connection to the conversion server, as the Linux front ends keep theirs (`Linux/common/connection.cpp`):
//! greeted with hello, one request at a time answered in order, updates of the server's own shown between keys, and a
//! pause before trying again when the server cannot be reached.
//!
//! A reader thread reads everything the server sends. Answers go to the request waiting for them; updates are kept
//! (`ogura_protocol::Updates`: per input, every commit and the last view) and the text service's window is told, so
//! that it shows them when the app lets it change the text. An answer takes in the commits of the updates of its input
//! read before it, and their view, which it replaces: what is kept is only ever newer than the last answer. The key
//! handler never waits for the reader, only for its own answer.
//!
//! When the text service is activated and no server runs, it starts one (`server_start`) unless one is starting already,
//! and waits a short while for it (`START_TIME`): the app's thread waits meanwhile. A server not there by then is
//! connected at the first key after its pipe appears: finding no pipe is cheap, so it is tried again at every key, not
//! held back by `RETRY_TIME` as a failure that costs time is.

use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use ogura_protocol::{MessageReader, Reply, Request, Updates, LONGEST_MESSAGE};
use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
use windows::Win32::UI::WindowsAndMessaging::PostMessageW;

use crate::pipe::{self, Event, Pipe};
use crate::key_log;
use crate::server_start;

/// How long an answer may take: conversions on a slow processor take most of a second, and the first one loads the
/// models (connection.cpp: kAnswerTime)
const ANSWER_TIME: Duration = Duration::from_secs(10);
/// How long not to try again after the server could not be reached in a way that costs time: a busy pipe waited for, a
/// hello not answered (kRetryTime). No pipe at all is tried again at the next key
const RETRY_TIME: Duration = Duration::from_secs(3);
/// How long to wait for a free instance of the pipe
const OPEN_TIME: Duration = Duration::from_millis(500);
/// How long the app's thread waits at activation for a server that is starting. A server whose program and libraries
/// Windows has checked before listens within about a second after it is started; one that takes longer (the first
/// start for a user, a start right after Windows itself started) is connected at the first key
/// after it listens, the keys before it being the app's, instead of the app standing still meanwhile. Linux's
/// connection.cpp waits 10 s: there the wait does not hold an app's window
const START_TIME: Duration = Duration::from_secs(2);
/// How often to look for its pipe meanwhile
const START_POLL: Duration = Duration::from_millis(100);
/// After a key found no pipe and started a server, no other is started for this long (a server that cannot start is
/// not started again at every key)
const START_AGAIN: Duration = Duration::from_secs(10);
/// `ERROR_FILE_NOT_FOUND`: no pipe of the name, so no server
const NO_PIPE: i32 = 2;

/// What the reader shares with the text service's thread
#[derive(Default)]
pub struct Shared {
    updates: Mutex<Updates>,
    /// The window told of updates, and its message (0: none)
    window: AtomicIsize,
    message: AtomicIsize,
    /// Told and not yet looked at: one message for any number of updates
    told: AtomicBool,
}

impl Shared {
    /// The updates kept. Not held while waiting for anything
    pub fn updates(&self) -> MutexGuard<'_, Updates> {
        self.updates.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The window has seen the message: the next update tells it again
    pub fn seen(&self) {
        self.told.store(false, Ordering::SeqCst);
    }

    /// Posts to the window, unless it was told and has not looked yet
    pub fn tell(&self) {
        let window = self.window.load(Ordering::SeqCst);
        if window == 0 || self.told.swap(true, Ordering::SeqCst) {
            return;
        }
        let message = self.message.load(Ordering::SeqCst) as u32;
        let posted = unsafe { PostMessageW(Some(HWND(window as *mut _)), message, WPARAM(0), LPARAM(0)) };
        if posted.is_err() {
            self.told.store(false, Ordering::SeqCst);
        }
    }
}

/// The pipe while connected: the writing end, the answers the reader passes on, and the reader
struct Link {
    pipe: Pipe,
    answers: Receiver<Reply>,
    stop: Arc<Event>,
    reader: Option<JoinHandle<()>>,
}

impl Drop for Link {
    fn drop(&mut self) {
        self.stop.set();
        if let Some(reader) = self.reader.take() {
            let _ = reader.join();
        }
    }
}

#[derive(Default)]
pub struct Connection {
    link: Option<Link>,
    next_id: i64,
    retry_after: Option<Instant>,
    shared: Arc<Shared>,
    /// The last try found no pipe at all (not a busy one, nor a server that did not answer)
    found_no_pipe: bool,
    /// When a key last started a server (`ensure`)
    started_at: Option<Instant>,
}

impl Connection {
    pub fn is_connected(&self) -> bool {
        self.link.is_some()
    }

    pub fn shared(&self) -> &Arc<Shared> {
        &self.shared
    }

    /// Updates are told to `window` with `message` (posted, from the reader's thread). None: not told
    pub fn tell_updates_to(&self, window: Option<(HWND, u32)>) {
        let (window, message) = window.map_or((0, 0), |(window, message)| (window.0 as isize, message as isize));
        self.shared.message.store(message, Ordering::SeqCst);
        self.shared.window.store(window, Ordering::SeqCst);
        self.shared.seen();
    }

    /// Connects and greets the server when not connected. False when it cannot be reached (not tried again at once).
    /// No pipe at all: the server has ended (an install over this one, a crash), so one is started as the activation
    /// starts it, unless one is starting; not waited for: this key is the app's, and a key after the server listens
    /// connects. An app left open thus recovers by itself
    pub fn ensure(&mut self) -> bool {
        if self.ensure_by(None) {
            return true;
        }
        if self.found_no_pipe {
            self.start_unwaited();
        }
        false
    }

    /// Starts a server for a key that found none (no pipe at all), unless one is starting or one was started a moment
    /// ago (`START_AGAIN`); not waited for
    fn start_unwaited(&mut self) {
        if self.started_at.is_some_and(|at| at.elapsed() < START_AGAIN) {
            return;
        }
        if pipe::default_name().as_deref().is_some_and(server_start::is_starting) {
            return;
        }
        self.started_at = Some(Instant::now());
        let started = server_start::start();
        key_log::line(|| format!("server: none at a key, {}", started.map_or("none started".into(), |pid| format!("started pid {pid}"))));
    }

    /// As `ensure`, the greeting waited for until `by` at the latest (the activation's time), not `ANSWER_TIME`. A
    /// greeting not answered by then is not held against the server: the next key tries again
    fn ensure_by(&mut self, by: Option<Instant>) -> bool {
        if self.link.is_some() {
            return true;
        }
        if self.retry_after.is_some_and(|after| Instant::now() < after) {
            return false;
        }
        let opened = pipe::default_name().map(|name| Pipe::open(&name, OPEN_TIME));
        self.found_no_pipe = matches!(&opened, Some(Err(error)) if error.raw_os_error() == Some(NO_PIPE));
        let Some(Ok(pipe)) = opened else {
            // No pipe costs nothing to find: the next key looks again, and connects once the server listens
            self.retry_after = (!self.found_no_pipe).then(|| Instant::now() + RETRY_TIME);
            return false;
        };
        let Some(link) = self.start_reader(pipe) else {
            self.retry_after = Some(Instant::now() + RETRY_TIME);
            return false;
        };
        self.link = Some(link);
        self.next_id = 1;
        let deadline = by.map_or_else(|| Instant::now() + ANSWER_TIME, |by| by.min(Instant::now() + ANSWER_TIME));
        match self.request_by(Request::hello, deadline) {
            Some(reply) if reply.error.is_none() => {
                self.retry_after = None;
                key_log::line(|| "server: greeted".into());
                self.tell_settings();
                true
            }
            reply => {
                self.lose();
                let in_time = by.is_none_or(|by| Instant::now() < by);
                key_log::line(|| format!("server: greeting {}", if reply.is_some() { "refused" } else if in_time { "not answered" } else { "not answered in the activation's time" }));
                self.retry_after = (reply.is_some() || in_time).then(|| Instant::now() + RETRY_TIME);
                false
            }
        }
    }

    fn start_reader(&self, pipe: Pipe) -> Option<Link> {
        let reading = pipe.other_end().ok()?;
        let stop = Arc::new(Event::new().ok()?);
        let (send, answers) = mpsc::channel();
        let shared = Arc::clone(&self.shared);
        let stopped = Arc::clone(&stop);
        let reader = std::thread::Builder::new()
            .name("ogura-reader".into())
            .spawn(move || read(reading, &stopped, &send, &shared))
            .ok()?;
        Some(Link { pipe, answers, stop, reader: Some(reader) })
    }

    /// As `ensure`, and when there is no server at all, starts one (unless one is starting: `server_start::is_starting`)
    /// and waits up to `START_TIME` for it to answer. For the text service's activation: the app waits meanwhile
    pub fn ensure_starting_server(&mut self) -> bool {
        let began = Instant::now();
        if self.ensure_by(Some(began + START_TIME)) {
            key_log::line(|| "server: connected".into());
            return true;
        }
        if !self.found_no_pipe {
            return false;
        }
        let name = pipe::default_name();
        if name.as_deref().is_some_and(server_start::is_starting) {
            key_log::line(|| "server: starting, not listening yet".into());
        } else if let Some(started) = server_start::start() {
            key_log::line(|| format!("server: none, started pid {started}"));
        } else {
            key_log::line(|| "server: none, and none started".into());
            return false;
        }
        let deadline = began + START_TIME;
        while Instant::now() < deadline {
            std::thread::sleep(START_POLL);
            // Each look is a try of its own, not held back by the pause after a failed one
            self.retry_after = None;
            if self.ensure_by(Some(deadline)) {
                key_log::line(|| format!("server: connected after {} ms", began.elapsed().as_millis()));
                return true;
            }
            // A pipe that is there but did not answer hello: the server is someone else's business now
            if !self.found_no_pipe {
                return false;
            }
        }
        key_log::line(|| format!("server: no pipe after {} ms", began.elapsed().as_millis()));
        false
    }

    /// The settings this user keeps (`ogura_store`), told to the server after each greeting, so that a server started
    /// after they were changed has them too; nothing when none was ever set. Not waited for: its answer is passed over
    /// by the next request's wait (an answer to another request). The settings program tells a running server itself
    fn tell_settings(&mut self) {
        let settings = ogura_store::registry::load();
        if ogura_store::is_empty(&settings) {
            return;
        }
        let id = self.next_id;
        self.next_id += 1;
        let request = Request::settings(id, settings);
        let Some(link) = self.link.as_mut() else {
            return;
        };
        let sent = serde_json::to_vec(&request)
            .ok()
            .filter(|json| json.len() <= LONGEST_MESSAGE)
            .and_then(|json| link.pipe.write_all(&ogura_protocol::frame(&json), Instant::now() + ANSWER_TIME).ok());
        key_log::line(|| format!("server: settings told {}", if sent.is_some() { "" } else { "(not sent)" }));
        if sent.is_none() {
            self.lose();
        }
    }

    /// Sends a request made with its number and waits for its answer. None when the server is gone; then, when its pipe
    /// is gone too (the server ended, not hung), a server is started at once, so that the key after this one finds it
    pub fn request(&mut self, make: impl FnOnce(i64) -> Request) -> Option<Reply> {
        let reply = self.request_by(make, Instant::now() + ANSWER_TIME);
        if reply.is_none() && pipe::default_name().is_some_and(|name| !pipe::exists(&name)) {
            self.start_unwaited();
        }
        reply
    }

    /// As `request`, the answer waited for until `deadline`
    fn request_by(&mut self, make: impl FnOnce(i64) -> Request, deadline: Instant) -> Option<Reply> {
        let id = self.next_id;
        self.next_id += 1;
        let request = make(id);
        let link = self.link.as_mut()?;
        let sent = serde_json::to_vec(&request)
            .ok()
            .filter(|json| json.len() <= LONGEST_MESSAGE)
            .and_then(|json| link.pipe.write_all(&ogura_protocol::frame(&json), deadline).ok());
        if sent.is_none() {
            self.lose();
            return None;
        }
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            match link.answers.recv_timeout(left) {
                Ok(reply) if reply.id == Some(id) => return Some(reply),
                // The answer to a request given up on
                Ok(_) => continue,
                Err(RecvTimeoutError::Timeout | RecvTimeoutError::Disconnected) => break,
            }
        }
        self.lose();
        None
    }

    /// The server is gone, and with it what the inputs held
    pub fn lose(&mut self) {
        // Its reader stopped and waited for
        self.link = None;
        self.shared.updates().clear();
    }
}

/// The reader: everything the server sends, until the pipe closes or `stop` is set. Answers go to `answers`, updates
/// are kept in `shared` and told
fn read(mut pipe: Pipe, stop: &Event, answers: &Sender<Reply>, shared: &Shared) {
    let mut reader = MessageReader::new();
    let mut buffer = vec![0u8; 64 * 1024];
    loop {
        let count = match pipe.read_until(&mut buffer, None, Some(stop)) {
            Ok(count) if count > 0 => count,
            // Closed, failed or stopped: the dropped sender tells a waiting request
            _ => return,
        };
        reader.append(&buffer[..count]);
        loop {
            match reader.next_message() {
                Ok(Some(message)) => {
                    // A message that is not a reply is left out, as connection.cpp does
                    let Ok(mut reply) = serde_json::from_slice::<Reply>(&message) else { continue };
                    if reply.id.is_some() {
                        shared.updates().absorb(&mut reply);
                        if answers.send(reply).is_err() {
                            return;
                        }
                    } else if shared.updates().push(reply) {
                        shared.tell();
                    }
                }
                Ok(None) => break,
                Err(_) => return,
            }
        }
    }
}
