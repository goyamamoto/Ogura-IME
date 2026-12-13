#if os(Windows)
import Foundation
import WinSDK

/// The one place that says a server for a pipe is starting or running, on Windows: a named mutex of the user's, which
/// the server takes as the first thing it does and holds until it ends. Several front ends that find no server start one
/// each, at about the same moment (every app where the input method is chosen does); all but the first to take the lock
/// end before doing any of the start-up's work. Its name is the pipe's, so a server on another pipe (a test's, through
/// OGURA_PIPE) has a lock of its own. The pipe's own check (FILE_FLAG_FIRST_PIPE_INSTANCE, NamedPipeTransport.swift)
/// stays: it is what a server of another session of the same user meets, the lock being the session's.
///
/// The Windows text service (Windows/rust/ogura-tsf, server_start.rs) looks at the same lock: while it is held, it does
/// not start another server but waits for this one's pipe.
public enum ServerLock {
    public enum Outcome: Equatable, Sendable {
        /// This process holds the lock until it ends
        case taken
        /// Another server holds it
        case held
        /// The lock could not be made (Windows' error): the pipe's check alone decides
        case unavailable(DWORD)
    }

    /// The lock's name for the pipe `\\.\pipe\<name>`: `Local\ogura-server-<name>` (a name of the session's objects; a
    /// mutex's name has no backslash after the namespace's)
    public static func name(pipe: String) -> String {
        let prefix = #"\\.\pipe\"#
        let last = pipe.hasPrefix(prefix) ? String(pipe.dropFirst(prefix.count)) : pipe
        return #"Local\ogura-server-"# + last.replacingOccurrences(of: #"\"#, with: "_")
    }

    nonisolated(unsafe) private static var handle: HANDLE?

    /// Takes the lock for the pipe, for as long as this process lives (held by the calling thread: the main thread, which
    /// lives as long as the process). Only the user (and the system) may open it
    public static func take(pipe: String) -> Outcome {
        guard let sid = Listener.userSID() else {
            return .unavailable(DWORD(ERROR_INVALID_SID))
        }
        var descriptor: PSECURITY_DESCRIPTOR?
        let rules = "D:P(A;;GA;;;\(sid))(A;;GA;;;SY)"
        guard rules.withCString(encodedAs: UTF16.self, {
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &descriptor, nil)
        }), let descriptor else {
            return .unavailable(GetLastError())
        }
        defer { LocalFree(descriptor) }
        var attributes = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: descriptor, bInheritHandle: false)
        let mutex = Self.name(pipe: pipe).withCString(encodedAs: UTF16.self) { CreateMutexW(&attributes, false, $0) }
        guard let mutex else {
            return .unavailable(GetLastError())
        }
        // Not waited for: a lock held is another server's. One left by a server that ended without letting go (abandoned)
        // is this one's now
        // WAIT_OBJECT_0, WAIT_ABANDONED and WAIT_TIMEOUT (casts in the SDK's headers, not imported)
        switch WaitForSingleObject(mutex, 0) {
        case 0, 0x80:
            Self.handle = mutex
            return .taken
        case 0x102:
            CloseHandle(mutex)
            return .held
        default:
            let error = GetLastError()
            CloseHandle(mutex)
            return .unavailable(error)
        }
    }
}
#endif
