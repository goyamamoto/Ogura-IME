//! Where the server listens, for the text service and the settings program alike

use windows::core::PWSTR;
use windows::Win32::Foundation::{CloseHandle, LocalFree, HANDLE, HLOCAL};
use windows::Win32::Security::Authorization::ConvertSidToStringSidW;
use windows::Win32::Security::{GetTokenInformation, TokenUser, TOKEN_QUERY, TOKEN_USER};
use windows::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

/// The server's pipe for this user: `\\.\pipe\ogura-engine-<the user's SID>`, or what `OGURA_PIPE` names (as the
/// Linux front ends take `OGURA_SOCKET`)
pub fn pipe_name() -> Option<String> {
    if let Ok(name) = std::env::var("OGURA_PIPE") {
        if !name.is_empty() {
            return Some(name);
        }
    }
    user_sid().map(|sid| format!(r"\\.\pipe\ogura-engine-{sid}"))
}

/// The SID of the user this process runs as, in its string form (S-1-5-21-…)
fn user_sid() -> Option<String> {
    unsafe {
        let mut token = HANDLE::default();
        OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token).ok()?;
        let mut size = 0u32;
        let _ = GetTokenInformation(token, TokenUser, None, 0, &mut size);
        let mut buffer = vec![0u8; size as usize];
        let got = GetTokenInformation(token, TokenUser, Some(buffer.as_mut_ptr().cast()), size, &mut size);
        let _ = CloseHandle(token);
        got.ok()?;
        let user = &*(buffer.as_ptr() as *const TOKEN_USER);
        let mut text = PWSTR::null();
        ConvertSidToStringSidW(user.User.Sid, &mut text).ok()?;
        let sid = text.to_string().ok();
        let _ = LocalFree(Some(HLOCAL(text.0.cast())));
        sid
    }
}
