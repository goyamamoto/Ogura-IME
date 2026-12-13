//! Starting the conversion server when the text service finds none, as the Linux front ends start theirs
//! (`Linux/common/connection.cpp`): `ogura-server.exe` in this DLL's folder, with no window and no console, holding none
//! of the app's handles, and outside the app's job when the job allows it, so that the server outlives the app. The server
//! ends by itself when no text service has been connected for a while.
//!
//! A server that is starting holds a lock named after its pipe from its first moment of its own until it ends (Ogura's
//! `Linux/server`, ServerLock.swift); while it is there, no other is started. Windows checks a new program before it
//! runs (seconds, measured: Windows/docs/development.md), and a server is not seen there before; one started meanwhile
//! finds the lock taken and ends before any of the start-up's work.
//!
//! Not started from an app in an AppContainer or below the medium integrity level (a Store app's process, a browser's
//! sandbox): the server would run with that app's limits, and such an app cannot open the server's pipe anyway (Windows/docs/development.md).
//!
//! From an app run as administrator (high integrity level or more), the server is started as a child of the session's
//! shell (explorer.exe), so that it gets the shell's token: the user's normal level, not the app's administrator rights
//! (Windows/docs/development.md), and with the owner and default DACL of the shell's token on its process, so that the
//! user's ordinary programs may end it as they may a server a medium app started. When that is not possible (no shell window, the shell is another user's, Windows
//! refuses a step), it is started directly as from any other app: an elevated app still gets Japanese. Nothing here waits
//! or sends the shell a message: it runs on the key path. The key log says which way was taken and how long it took.

use std::path::PathBuf;
use std::time::Instant;

use windows::core::{HSTRING, PWSTR};
use windows::Win32::System::Threading::{OpenMutexW, SYNCHRONIZATION_SYNCHRONIZE};
use windows::Win32::Foundation::{CloseHandle, LocalFree, ERROR_ACCESS_DENIED, HANDLE, HLOCAL};
use windows::Win32::Security::{
    EqualSid, GetSidSubAuthority, GetSidSubAuthorityCount, GetTokenInformation, InitializeSecurityDescriptor,
    SetSecurityDescriptorDacl, SetSecurityDescriptorOwner, SetSecurityDescriptorSacl, LABEL_SECURITY_INFORMATION, TokenDefaultDacl, TokenIntegrityLevel, TokenIsAppContainer,
    TokenOwner, TokenUser, ACL, PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, SECURITY_DESCRIPTOR, TOKEN_DEFAULT_DACL,
    TOKEN_INFORMATION_CLASS, TOKEN_MANDATORY_LABEL, TOKEN_OWNER, TOKEN_QUERY, TOKEN_USER,
};
use windows::Win32::System::SystemServices::{SECURITY_DESCRIPTOR_REVISION, SECURITY_MANDATORY_HIGH_RID, SECURITY_MANDATORY_MEDIUM_RID};
use windows::Win32::System::Threading::{
    CreateProcessW, DeleteProcThreadAttributeList, GetCurrentProcess, InitializeProcThreadAttributeList, OpenProcess,
    OpenProcessToken, UpdateProcThreadAttribute, CREATE_BREAKAWAY_FROM_JOB, CREATE_DEFAULT_ERROR_MODE, CREATE_NO_WINDOW,
    DETACHED_PROCESS, EXTENDED_STARTUPINFO_PRESENT, LPPROC_THREAD_ATTRIBUTE_LIST, PROCESS_CREATE_PROCESS,
    PROCESS_CREATION_FLAGS, PROCESS_INFORMATION, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_READ_CONTROL,
    PROC_THREAD_ATTRIBUTE_PARENT_PROCESS,
    STARTUPINFOEXW, STARTUPINFOW,
};
use windows::Win32::Security::Authorization::{GetSecurityInfo, SE_KERNEL_OBJECT};
use windows::Win32::UI::WindowsAndMessaging::{GetShellWindow, GetWindowThreadProcessId};

use crate::key_log;
use crate::registry;

/// The server's program: beside this DLL
const SERVER: &str = "ogura-server.exe";

/// Starts the server. Its process id, or None when it was not started: no server beside the DLL, an app that must not
/// start it, or Windows refused
pub fn start() -> Option<u32> {
    let level = own_level().filter(|level| *level >= SECURITY_MANDATORY_MEDIUM_RID as u32)?;
    let program = server_path()?;
    let folder = program.parent().map(|folder| HSTRING::from(folder.as_os_str()));
    // DETACHED_PROCESS: no console at all (CREATE_NO_WINDOW is ignored with it, Microsoft's "Process Creation Flags");
    // the server writes nothing then (Linux/server main.swift)
    let flags = CREATE_NO_WINDOW | DETACHED_PROCESS | CREATE_DEFAULT_ERROR_MODE;
    let began = Instant::now();
    if level < SECURITY_MANDATORY_HIGH_RID as u32 {
        // An ordinary app: the server is its child, as it always was
        let started = launch_with_breakaway(&program, folder.as_ref(), flags, None, None).ok();
        key_log::line(|| format!("server start: directly (level 0x{level:X}) {} in {} us", outcome(started), began.elapsed().as_micros()));
        return started;
    }
    // An app run as administrator: the server as the shell's child, at the user's normal level
    match start_from_shell(&program, folder.as_ref(), flags) {
        Ok((pid, shell, descriptor)) => {
            key_log::line(|| format!("server start: from the shell (pid {shell}) (level 0x{level:X}) started pid {pid} {descriptor} in {} us", began.elapsed().as_micros()));
            Some(pid)
        }
        Err(failed) => {
            let started = launch_with_breakaway(&program, folder.as_ref(), flags, None, None).ok();
            key_log::line(|| {
                format!("server start: directly (level 0x{level:X}), the shell's way failed at {failed} {} in {} us", outcome(started), began.elapsed().as_micros())
            });
            started
        }
    }
}

fn outcome(started: Option<u32>) -> String {
    started.map_or("none started".into(), |pid| format!("started pid {pid}"))
}

/// The server started as a child of the session's shell process, which gives it the shell's token, and with the owner
/// and default DACL of the shell's token and the shell process's own label on its process and thread: what Windows puts
/// on a process the shell creates,
/// so that the user's ordinary programs may open and end it as they may a server started from a medium app. The started
/// pid, the shell's, and what became of the descriptor; or the step that failed and why
fn start_from_shell(program: &std::path::Path, folder: Option<&HSTRING>, flags: PROCESS_CREATION_FLAGS) -> Result<(u32, u32, String), String> {
    unsafe {
        // GetWindowThreadProcessId reads the window's owner: no message is sent to the shell
        let window = GetShellWindow();
        if window.is_invalid() {
            return Err("GetShellWindow: no shell window".into());
        }
        let mut shell_pid = 0u32;
        GetWindowThreadProcessId(window, Some(&mut shell_pid));
        if shell_pid == 0 {
            return Err("GetWindowThreadProcessId: no process".into());
        }
        let shell = OpenProcess(PROCESS_CREATE_PROCESS | PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_READ_CONTROL, false, shell_pid)
            .map_err(|error| format!("OpenProcess({shell_pid}): {}", describe(error.code())))?;
        let mut shell_token = HANDLE::default();
        if let Err(error) = OpenProcessToken(shell, TOKEN_QUERY, &mut shell_token) {
            let _ = CloseHandle(shell);
            return Err(format!("OpenProcessToken(the shell): {}", describe(error.code())));
        }
        let result = (|| {
            // The pipe is named after the user: another user's shell would start a server for that user
            let theirs = token_information(shell_token, TokenUser).map_err(|error| format!("the shell's token user: {}", describe(error)))?;
            let ours = token_user(GetCurrentProcess()).ok_or_else(|| "this process's token user: not read".to_string())?;
            if EqualSid(user_sid(&theirs), user_sid(&ours)).is_err() {
                return Err("the shell is another user's".to_string());
            }
            // The descriptor: the shell token's owner and default DACL, in buffers that outlive CreateProcessW
            let owner = token_information(shell_token, TokenOwner).map_err(|error| format!("TokenOwner: {}", describe(error)));
            let dacl = token_information(shell_token, TokenDefaultDacl).map_err(|error| format!("TokenDefaultDacl: {}", describe(error)));
            // The shell process's own mandatory label (its SACL holds only that): without it, Windows labels the new
            // process with this process's level (high), and the user's medium programs could not open or end it
            let mut label_acl: *mut ACL = std::ptr::null_mut();
            let mut label_descriptor = PSECURITY_DESCRIPTOR::default();
            let label = GetSecurityInfo(shell, SE_KERNEL_OBJECT, LABEL_SECURITY_INFORMATION, None, None, None, Some(&mut label_acl), Some(&mut label_descriptor));
            let label = if label.is_ok() && !label_acl.is_null() { Ok(label_acl) } else { Err(format!("GetSecurityInfo(the shell's label): error {}", label.0)) };
            // Two descriptors, in buffers that outlive CreateProcessW: the shell token's owner and default DACL with the
            // shell's label, and the same without the label (the next way when the first cannot be had)
            let mut with_label = SECURITY_DESCRIPTOR::default();
            let mut without_label = SECURITY_DESCRIPTOR::default();
            let owner_dacl: Result<(&[usize], &[usize]), String> = match (&owner, &dacl) {
                (Ok(owner), Ok(dacl)) => Ok((owner.as_slice(), dacl.as_slice())),
                (Err(error), _) | (_, Err(error)) => Err(error.clone()),
            };
            let without_built = owner_dacl.clone().and_then(|(owner, dacl)| owner_and_dacl(&mut without_label, owner, dacl));
            let with_built = match (&owner_dacl, &label) {
                (Ok((owner, dacl)), Ok(label)) => owner_and_dacl(&mut with_label, owner, dacl).and_then(|()| {
                    let pointer = PSECURITY_DESCRIPTOR((&mut with_label as *mut SECURITY_DESCRIPTOR).cast());
                    SetSecurityDescriptorSacl(pointer, true, Some(*label as *const ACL), false)
                        .map_err(|error| format!("SetSecurityDescriptorSacl: {}", describe(error.code())))
                }),
                (Err(error), _) | (_, Err(error)) => Err(error.clone()),
            };
            let attributes_of = |descriptor: &mut SECURITY_DESCRIPTOR| SECURITY_ATTRIBUTES {
                nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
                lpSecurityDescriptor: (descriptor as *mut SECURITY_DESCRIPTOR).cast(),
                bInheritHandle: false.into(),
            };
            let security_with = attributes_of(&mut with_label);
            let security_without = attributes_of(&mut without_label);
            let mut size = 0usize;
            let _ = InitializeProcThreadAttributeList(None, 1, None, &mut size);
            if size == 0 {
                return Err("InitializeProcThreadAttributeList: no size".to_string());
            }
            // usize items: the list is aligned as Windows wants it
            let mut buffer = vec![0usize; size.div_ceil(std::mem::size_of::<usize>())];
            let list = LPPROC_THREAD_ATTRIBUTE_LIST(buffer.as_mut_ptr().cast());
            InitializeProcThreadAttributeList(Some(list), 1, None, &mut size)
                .map_err(|error| format!("InitializeProcThreadAttributeList: {}", describe(error.code())))?;
            let launched = (|| {
                UpdateProcThreadAttribute(
                    list,
                    0,
                    PROC_THREAD_ATTRIBUTE_PARENT_PROCESS as usize,
                    Some((&shell as *const HANDLE).cast()),
                    std::mem::size_of::<HANDLE>(),
                    None,
                    None,
                )
                .map_err(|error| format!("UpdateProcThreadAttribute: {}", describe(error.code())))?;
                let flags = flags | EXTENDED_STARTUPINFO_PRESENT;
                // Owner, DACL and label; then owner and DACL; then no descriptor (the level matters more than who may
                // end the server). Each way that was not taken is named with its step and error
                let mut not_taken = Vec::new();
                match &with_built {
                    Ok(()) => match launch_with_breakaway(program, folder, flags, Some(list), Some(&security_with)) {
                        Ok(pid) => return Ok((pid, "with the shell's owner, DACL and label".to_string())),
                        Err(error) => not_taken.push(format!("with the label: CreateProcessW: {}", describe(error))),
                    },
                    Err(step) => not_taken.push(format!("with the label: {step}")),
                }
                match &without_built {
                    Ok(()) => match launch_with_breakaway(program, folder, flags, Some(list), Some(&security_without)) {
                        Ok(pid) => return Ok((pid, format!("with the shell's owner and DACL only ({})", not_taken.join("; ")))),
                        Err(error) => not_taken.push(format!("owner and DACL: CreateProcessW: {}", describe(error))),
                    },
                    Err(step) => not_taken.push(format!("owner and DACL: {step}")),
                }
                launch_with_breakaway(program, folder, flags, Some(list), None)
                    .map(|pid| (pid, format!("without a descriptor ({})", not_taken.join("; "))))
                    .map_err(|error| format!("CreateProcessW: {} ({})", describe(error), not_taken.join("; ")))
            })();
            DeleteProcThreadAttributeList(list);
            if !label_descriptor.0.is_null() {
                let _ = LocalFree(Some(HLOCAL(label_descriptor.0)));
            }
            launched
        })();
        let _ = CloseHandle(shell_token);
        let _ = CloseHandle(shell);
        result.map(|(pid, descriptor)| (pid, shell_pid, descriptor))
    }
}

/// A security descriptor (absolute) with the owner of a TOKEN_OWNER buffer and the DACL of a TOKEN_DEFAULT_DACL buffer,
/// neither defaulted. The buffers must outlive the descriptor's use
fn owner_and_dacl(descriptor: &mut SECURITY_DESCRIPTOR, owner: &[usize], dacl: &[usize]) -> Result<(), String> {
    unsafe {
        let pointer = PSECURITY_DESCRIPTOR((descriptor as *mut SECURITY_DESCRIPTOR).cast());
        InitializeSecurityDescriptor(pointer, SECURITY_DESCRIPTOR_REVISION)
            .map_err(|error| format!("InitializeSecurityDescriptor: {}", describe(error.code())))?;
        let owner_sid = (*(owner.as_ptr() as *const TOKEN_OWNER)).Owner;
        SetSecurityDescriptorOwner(pointer, Some(owner_sid), false)
            .map_err(|error| format!("SetSecurityDescriptorOwner: {}", describe(error.code())))?;
        let default_dacl = (*(dacl.as_ptr() as *const TOKEN_DEFAULT_DACL)).DefaultDacl;
        SetSecurityDescriptorDacl(pointer, true, Some(default_dacl as *const ACL), false)
            .map_err(|error| format!("SetSecurityDescriptorDacl: {}", describe(error.code())))
    }
}

/// Out of the app's job, so that the app's end does not end the server; a job that does not allow it refuses, and the
/// server is started in it then
fn launch_with_breakaway(
    program: &std::path::Path,
    folder: Option<&HSTRING>,
    flags: PROCESS_CREATION_FLAGS,
    attributes: Option<LPPROC_THREAD_ATTRIBUTE_LIST>,
    security: Option<&SECURITY_ATTRIBUTES>,
) -> Result<u32, windows::core::HRESULT> {
    launch(program, folder, flags | CREATE_BREAKAWAY_FROM_JOB, attributes, security)
        .or_else(|error| if error == ERROR_ACCESS_DENIED.to_hresult() { launch(program, folder, flags, attributes, security) } else { Err(error) })
}

fn describe(error: windows::core::HRESULT) -> String {
    format!("error {} (0x{:08X})", error.0 as u32 & 0xFFFF, error.0 as u32)
}

/// A process's token user (TOKEN_USER and the SID after it), read with TOKEN_QUERY
fn token_user(process: HANDLE) -> Option<Vec<usize>> {
    unsafe {
        let mut token = HANDLE::default();
        OpenProcessToken(process, TOKEN_QUERY, &mut token).ok()?;
        let user = token_information(token, TokenUser).ok();
        let _ = CloseHandle(token);
        user
    }
}

/// A piece of a token's information in a buffer of its own (usize items: the structures hold pointers into it)
fn token_information(token: HANDLE, class: TOKEN_INFORMATION_CLASS) -> Result<Vec<usize>, windows::core::HRESULT> {
    unsafe {
        let mut size = 0u32;
        let _ = GetTokenInformation(token, class, None, 0, &mut size);
        let mut buffer = vec![0usize; (size as usize).div_ceil(std::mem::size_of::<usize>()).max(1)];
        GetTokenInformation(token, class, Some(buffer.as_mut_ptr().cast()), size, &mut size).map_err(|error| error.code())?;
        Ok(buffer)
    }
}

fn user_sid(token_user: &[usize]) -> windows::Win32::Security::PSID {
    unsafe { (*(token_user.as_ptr() as *const TOKEN_USER)).User.Sid }
}

/// The server's lock for the pipe `\\.\pipe\<name>`: `Local\ogura-server-<name>`, backslashes in the name as `_`
/// (as ServerLock.swift names it)
pub fn lock_name(pipe: &str) -> String {
    let last = pipe.strip_prefix(r"\\.\pipe\").unwrap_or(pipe);
    format!(r"Local\ogura-server-{}", last.replace('\\', "_"))
}

/// Whether a server for the pipe holds its lock: it is starting, or runs
pub fn is_starting(pipe: &str) -> bool {
    let name = HSTRING::from(lock_name(pipe));
    match unsafe { OpenMutexW(SYNCHRONIZATION_SYNCHRONIZE, false, &name) } {
        Ok(handle) => {
            unsafe {
                let _ = CloseHandle(handle);
            }
            true
        }
        Err(_) => false,
    }
}

fn server_path() -> Option<PathBuf> {
    let dll = PathBuf::from(registry::module_path().ok()?);
    let program = dll.parent()?.join(SERVER);
    program.is_file().then_some(program)
}

fn launch(
    program: &std::path::Path,
    folder: Option<&HSTRING>,
    flags: PROCESS_CREATION_FLAGS,
    attributes: Option<LPPROC_THREAD_ATTRIBUTE_LIST>,
    security: Option<&SECURITY_ATTRIBUTES>,
) -> Result<u32, windows::core::HRESULT> {
    let application = HSTRING::from(program.as_os_str());
    // The command line is written to by CreateProcessW: its own buffer, the program quoted
    let mut command: Vec<u16> = format!("\"{}\"", program.display()).encode_utf16().chain(std::iter::once(0)).collect();
    // With attributes (the shell as the parent) the extended form, which EXTENDED_STARTUPINFO_PRESENT in the flags says
    let startup = STARTUPINFOEXW {
        StartupInfo: STARTUPINFOW {
            cb: if attributes.is_some() { std::mem::size_of::<STARTUPINFOEXW>() } else { std::mem::size_of::<STARTUPINFOW>() } as u32,
            ..Default::default()
        },
        lpAttributeList: attributes.unwrap_or_default(),
    };
    let mut process = PROCESS_INFORMATION::default();
    let directory = folder.map_or(windows::core::PCWSTR::null(), |folder| windows::core::PCWSTR(folder.as_ptr()));
    unsafe {
        CreateProcessW(
            &application,
            Some(PWSTR(command.as_mut_ptr())),
            // The process's and its thread's security: the shell token's owner and default DACL on the shell's way
            security.map(|security| security as *const SECURITY_ATTRIBUTES),
            security.map(|security| security as *const SECURITY_ATTRIBUTES),
            // None of the app's handles
            false,
            flags,
            None,
            directory,
            &startup.StartupInfo,
            &mut process,
        )
        .map_err(|error| error.code())?;
        let _ = CloseHandle(process.hThread);
        let _ = CloseHandle(process.hProcess);
    }
    Ok(process.dwProcessId)
}

/// This process's integrity level (the last subauthority of its label: 0x2000 medium, 0x3000 high), or None in an
/// AppContainer or when the token cannot be read. The server is started from the medium level up (an ordinary app, or
/// one run as administrator)
fn own_level() -> Option<u32> {
    unsafe {
        let mut token = HANDLE::default();
        OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token).ok()?;
        let level = (|| {
            let mut is_app_container = 0u32;
            let mut size = 0u32;
            GetTokenInformation(
                token,
                TokenIsAppContainer,
                Some((&mut is_app_container as *mut u32).cast()),
                std::mem::size_of::<u32>() as u32,
                &mut size,
            )
            .ok()?;
            if is_app_container != 0 {
                return None;
            }
            let _ = GetTokenInformation(token, TokenIntegrityLevel, None, 0, &mut size);
            // usize items: TOKEN_MANDATORY_LABEL holds a pointer
            let mut buffer = vec![0usize; (size as usize).div_ceil(std::mem::size_of::<usize>())];
            GetTokenInformation(token, TokenIntegrityLevel, Some(buffer.as_mut_ptr().cast()), size, &mut size).ok()?;
            let label = &*(buffer.as_ptr() as *const TOKEN_MANDATORY_LABEL);
            let count = *GetSidSubAuthorityCount(label.Label.Sid);
            if count == 0 {
                return None;
            }
            Some(*GetSidSubAuthority(label.Label.Sid, u32::from(count) - 1))
        })();
        let _ = CloseHandle(token);
        level
    }
}

#[cfg(test)]
mod tests {
    use super::lock_name;

    /// As ServerLock.swift of Ogura's `Linux/server` names it (its test `lockName` has the same three)
    #[test]
    fn lock_is_named_after_the_pipe() {
        assert_eq!(lock_name(r"\\.\pipe\ogura-engine-S-1-5-21-1-2-3-1001"), r"Local\ogura-server-ogura-engine-S-1-5-21-1-2-3-1001");
        assert_eq!(lock_name(r"\\.\pipe\a\b"), r"Local\ogura-server-a_b");
        assert_eq!(lock_name("plain"), r"Local\ogura-server-plain");
    }
}
