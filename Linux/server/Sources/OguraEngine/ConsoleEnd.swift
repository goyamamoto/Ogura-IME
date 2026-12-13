#if os(Windows)
import Foundation
import WinSDK

/// The end of the console session the server runs in, on Windows: Ctrl+C, Ctrl+Break, the console's window closed, the
/// user signing out, Windows shutting down (Linux: the signals, in ogura-server's main.swift)
public enum ConsoleEnd {
    nonisolated(unsafe) private static var action: (@MainActor () -> Void)?

    /// `action` runs on the main actor at the end, and is to end the process (exit)
    @MainActor
    public static func onEnd(_ action: @escaping @MainActor () -> Void) {
        Self.action = action
        // Ctrl+C as it is meant, even when the program that started this one had it ignored (which is inherited)
        SetConsoleCtrlHandler(nil, false)
        SetConsoleCtrlHandler(Self.handler, true)
    }

    /// Called on a thread of the system's, not the main actor's: a closure written where the main actor is (main.swift's
    /// top level) would trap there, checking its actor. The main queue does the work; this waits for it, since for a closed
    /// window, signing out and shutting down Windows ends the process once this returns
    private static let handler: PHANDLER_ROUTINE = { _ in
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                ConsoleEnd.action?()
            }
        }
        Sleep(DWORD.max)
        return true
    }
}
#endif
