import Foundation
#if os(Windows)
import WinSDK
#endif

/// A log of how the server starts, for finding out where the first start's time goes (Windows).
///
/// Off unless the user's registry names a file: `HKCU\Software\Ogura`, value `StartLog` (a string, the file's path), as the
/// Windows text service's `KeyLog` (Windows/rust/ogura-tsf, key_log.rs). Each line is one step of one server process:
/// the local time, the process, the milliseconds since the process was created, and the step. Several servers may write
/// to the same file: each line is one append. Nothing typed is written. On Linux it writes nothing.
public enum StartLog {
    /// Writes a line for the step
    public static func note(_ step: @autoclosure () -> String) {
        #if os(Windows)
        guard let file = Self.file else {
            return
        }
        var now = SYSTEMTIME()
        GetLocalTime(&now)
        func padded(_ value: WORD, _ width: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        let time = "\(padded(now.wHour, 2)):\(padded(now.wMinute, 2)):\(padded(now.wSecond, 2)).\(padded(now.wMilliseconds, 3))"
        let line = "\(time) \(GetCurrentProcessId()) +\(Self.sinceCreation()) \(step())\r\n"
        let bytes = Array(line.utf8)
        var written: DWORD = 0
        _ = WriteFile(file, bytes, DWORD(bytes.count), &written, nil)
        #endif
    }

    /// As `note`, once per process for each step
    public static func first(_ step: @autoclosure () -> String) {
        #if os(Windows)
        guard Self.file != nil else {
            return
        }
        let step = step()
        let isFirst = Self.lock.withLock { Self.seen.insert(step).inserted }
        if isFirst {
            Self.note(step)
        }
        #endif
    }

    #if os(Windows)
    nonisolated(unsafe) private static var seen: Set<String> = []
    private static let lock = NSLock()

    /// The log's file, opened to append, when the registry names one
    nonisolated(unsafe) private static let file: HANDLE? = {
        var buffer = [WCHAR](repeating: 0, count: 1024)
        var size = DWORD(buffer.count * MemoryLayout<WCHAR>.size)
        let status = RegGetValueW(HKEY_CURRENT_USER, "Software\\Ogura".wide, "StartLog".wide, DWORD(RRF_RT_REG_SZ), nil, &buffer, &size)
        guard status == ERROR_SUCCESS, buffer[0] != 0 else {
            return nil
        }
        let handle = CreateFileW(
            buffer, DWORD(FILE_APPEND_DATA), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_ALWAYS),
            DWORD(FILE_ATTRIBUTE_NORMAL), nil
        )
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            return nil
        }
        return handle
    }()

    /// Milliseconds since this process was created
    private static func sinceCreation() -> Int64 {
        var creation = FILETIME(), exit = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(GetCurrentProcess(), &creation, &exit, &kernel, &user) else {
            return -1
        }
        var now = FILETIME()
        GetSystemTimePreciseAsFileTime(&now)
        func ticks(_ time: FILETIME) -> Int64 { Int64(time.dwHighDateTime) << 32 | Int64(time.dwLowDateTime) }
        return (ticks(now) - ticks(creation)) / 10_000
    }
    #endif
}

#if os(Windows)
private extension String {
    var wide: [WCHAR] { Array(self.utf16) + [0] }
}
#endif
