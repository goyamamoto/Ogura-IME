//! The client end of the server's named pipe: bytes with a time limit on each read and write.
//!
//! The pipe is opened for overlapped I/O, so that a server that hangs costs the app at most the time limit, not its
//! input, and so that one thread reads (the server's updates come at any time) while another writes. The server's end is Ogura's `Linux/server` (NamedPipeTransport.swift), on the same name.

use std::io;
use std::sync::Arc;
use std::time::{Duration, Instant};

use windows::core::HSTRING;
use windows::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_IO_INCOMPLETE, ERROR_IO_PENDING, ERROR_PIPE_BUSY, GENERIC_READ, GENERIC_WRITE, HANDLE,
    WAIT_OBJECT_0,
};
use windows::Win32::Storage::FileSystem::{
    CreateFileW, WriteFile, FILE_FLAG_OVERLAPPED, FILE_SHARE_NONE, OPEN_EXISTING, SECURITY_IDENTIFICATION,
    SECURITY_SQOS_PRESENT,
};
use windows::Win32::System::Pipes::WaitNamedPipeW;
use windows::Win32::System::Threading::{
    CreateEventW, ResetEvent, SetEvent, WaitForMultipleObjects, WaitForSingleObject, INFINITE,
};
use windows::Win32::System::IO::{CancelIoEx, GetOverlappedResult, OVERLAPPED};

/// Whether a pipe of that name is there (a server listens on it, busy or not)
pub fn exists(name: &str) -> bool {
    let wide = HSTRING::from(name);
    // No wait: true at once when an instance is free, false with ERROR_SEM_TIMEOUT when all are busy, false with
    // ERROR_FILE_NOT_FOUND when there is none
    unsafe { WaitNamedPipeW(&wide, 1).as_bool() || GetLastError() != windows::Win32::Foundation::ERROR_FILE_NOT_FOUND }
}

/// The server's pipe for this user (`ogura_store::server::pipe_name`: the settings program opens the same)
pub fn default_name() -> Option<String> {
    ogura_store::server::pipe_name()
}

/// The pipe's handle, shared by the two ends that use it at once: the key handler writes, the reader reads (overlapped
/// I/O lets both run on one handle, each with its own event)
struct Handle(HANDLE);

// The handle is the kernel's: any thread may use it
unsafe impl Send for Handle {}
unsafe impl Sync for Handle {}

impl Drop for Handle {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseHandle(self.0);
        }
    }
}

/// An event of our own (manual reset)
pub struct Event(HANDLE);

unsafe impl Send for Event {}
unsafe impl Sync for Event {}

impl Event {
    pub fn new() -> io::Result<Self> {
        unsafe { CreateEventW(None, true, false, None) }.map(Self).map_err(io::Error::other)
    }

    pub fn set(&self) {
        unsafe {
            let _ = SetEvent(self.0);
        }
    }
}

impl Drop for Event {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseHandle(self.0);
        }
    }
}

/// One end of the pipe: its reads or its writes, one at a time
pub struct Pipe {
    handle: Arc<Handle>,
    event: Event,
}

impl Pipe {
    /// Opens the pipe, waiting up to `wait` for a free instance. Fails at once when there is no server
    pub fn open(name: &str, wait: Duration) -> io::Result<Self> {
        let wide = HSTRING::from(name);
        let deadline = Instant::now() + wait;
        loop {
            // Identification only: a program pretending to be the server cannot act as this user
            let opened = unsafe {
                CreateFileW(
                    &wide,
                    (GENERIC_READ | GENERIC_WRITE).0,
                    FILE_SHARE_NONE,
                    None,
                    OPEN_EXISTING,
                    FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION,
                    None,
                )
            };
            match opened {
                Ok(handle) => {
                    let handle = Arc::new(Handle(handle));
                    return Ok(Self { handle, event: Event::new()? });
                }
                Err(_) if unsafe { GetLastError() } == ERROR_PIPE_BUSY && Instant::now() < deadline => {
                    let left = deadline.saturating_duration_since(Instant::now()).as_millis().max(1) as u32;
                    unsafe {
                        let _ = WaitNamedPipeW(&wide, left);
                    }
                }
                // The Win32 error kept: no pipe of that name (ERROR_FILE_NOT_FOUND) means no server
                Err(error) => return Err(io::Error::from_raw_os_error(error.code().0 & 0xFFFF)),
            }
        }
    }

    /// Another end of the same pipe, for another thread: the reader beside the writer
    pub fn other_end(&self) -> io::Result<Self> {
        Ok(Self { handle: Arc::clone(&self.handle), event: Event::new()? })
    }

    /// Writes all of `bytes` before the deadline
    pub fn write_all(&mut self, mut bytes: &[u8], deadline: Instant) -> io::Result<()> {
        while !bytes.is_empty() {
            let written = self.transfer(Some(deadline), None, |handle, overlapped| unsafe {
                WriteFile(handle, Some(bytes), None, Some(overlapped))
            })?;
            if written == 0 {
                return Err(io::ErrorKind::WriteZero.into());
            }
            bytes = &bytes[written..];
        }
        Ok(())
    }

    /// Reads what there is, at least one byte, waiting until the deadline (None: as long as it takes) or until `stop` is
    /// set. 0: the server closed the pipe
    pub fn read_until(&mut self, buffer: &mut [u8], deadline: Option<Instant>, stop: Option<&Event>) -> io::Result<usize> {
        match self.transfer(deadline, stop, |handle, overlapped| unsafe { crate::ffi::read_file(handle, buffer, overlapped) }) {
            Err(error) if error.raw_os_error() == Some(windows::Win32::Foundation::ERROR_BROKEN_PIPE.0 as i32) => Ok(0),
            other => other,
        }
    }

    /// One overlapped read or write, waited for until the deadline or `stop`, and cancelled after it
    fn transfer(
        &mut self,
        deadline: Option<Instant>,
        stop: Option<&Event>,
        start: impl FnOnce(HANDLE, *mut OVERLAPPED) -> windows::core::Result<()>,
    ) -> io::Result<usize> {
        let handle = self.handle.0;
        unsafe {
            let _ = ResetEvent(self.event.0);
        }
        let mut overlapped = OVERLAPPED { hEvent: self.event.0, ..Default::default() };
        if let Err(error) = start(handle, &mut overlapped) {
            if error.code() != ERROR_IO_PENDING.to_hresult() {
                return Err(io::Error::from_raw_os_error(error.code().0 & 0xFFFF));
            }
        }
        let left = match deadline {
            Some(deadline) => deadline.saturating_duration_since(Instant::now()).as_millis().min(u128::from(u32::MAX - 1)) as u32,
            None => INFINITE,
        };
        let waited = match stop {
            Some(stop) => unsafe { WaitForMultipleObjects(&[self.event.0, stop.0], false, left) },
            None => unsafe { WaitForSingleObject(self.event.0, left) },
        };
        let mut count = 0u32;
        if waited != WAIT_OBJECT_0 {
            unsafe {
                let _ = CancelIoEx(handle, Some(&overlapped));
                // The cancelled operation ends before `overlapped` goes away
                let _ = GetOverlappedResult(handle, &overlapped, &mut count, true);
            }
            return Err(io::ErrorKind::TimedOut.into());
        }
        match unsafe { GetOverlappedResult(handle, &overlapped, &mut count, false) } {
            Ok(()) => Ok(count as usize),
            Err(error) if error.code() == ERROR_IO_INCOMPLETE.to_hresult() => Err(io::ErrorKind::TimedOut.into()),
            Err(error) => Err(io::Error::from_raw_os_error(error.code().0 & 0xFFFF)),
        }
    }
}
