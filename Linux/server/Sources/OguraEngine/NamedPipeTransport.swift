#if os(Windows)
import Foundation
import LinuxSupport
import WinSDK

/// The server's named pipe on Windows, which only the user (and the system) can open (Linux: UnixSocketTransport.swift).
/// A thread of its own waits for the front ends; each front end's instance of the pipe has a thread that reads and one
/// that writes, and what they read is handed to the main queue, where it is answered as on Linux.
///
/// Not yet: apps in an AppContainer (they need ALL APPLICATION PACKAGES in the pipe's DACL) and apps of low integrity
/// (they need a low mandatory label on the pipe) cannot open it.
@MainActor
final class Listener {
    private let name: String
    private var acceptor: PipeAcceptor?
    private var onAccept: (@MainActor (Channel) -> Void)?
    private(set) var isAccepting = false

    init(path: String) {
        self.name = path
    }

    /// The user's pipe, which the Windows text service (Windows/rust/ogura-tsf, pipe.rs) opens: \\.\pipe\ogura-engine-<the
    /// user's SID>. OGURA_PIPE names another, as for the text service
    nonisolated static func defaultPath() -> String? {
        if let name = ProcessInfo.processInfo.environment["OGURA_PIPE"], !name.isEmpty {
            return name
        }
        return Self.userSID().map(Self.pipeName(sid:))
    }

    nonisolated static func pipeName(sid: String) -> String {
        #"\\.\pipe\ogura-engine-"# + sid
    }

    /// The SID of the user this process runs as (S-1-5-21-…)
    nonisolated static func userSID() -> String? {
        var text = [CChar](repeating: 0, count: 256)
        guard ogura_user_sid(&text, text.count), let end = text.firstIndex(of: 0) else {
            return nil
        }
        return String(decoding: text[..<end].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    func start(onAccept: @escaping @MainActor (Channel) -> Void) throws {
        guard let sid = Self.userSID() else {
            throw Server.Failure.cannotListen("the user this process runs as cannot be told")
        }
        let acceptor = try PipeAcceptor(name: self.name, sid: sid)
        self.onAccept = onAccept
        self.isAccepting = true
        self.acceptor = acceptor
        acceptor.run { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.acceptWaiting()
                }
            }
        }
    }

    func stopAccepting() {
        guard self.isAccepting else {
            return
        }
        self.isAccepting = false
        self.acceptor?.stop()
        for pipe in self.acceptor?.takeWaiting() ?? [] {
            CloseHandle(pipe.handle)
        }
    }

    /// After the connections are closed. The pipe's name goes with its last instance
    func close() {}

    /// Takes the front ends that are waiting
    func acceptWaiting() {
        for pipe in self.acceptor?.takeWaiting() ?? [] {
            if self.isAccepting, let onAccept = self.onAccept {
                onAccept(Channel(pipe: pipe))
            } else {
                CloseHandle(pipe.handle)
            }
        }
    }
}

/// A HANDLE handed from one thread to another
struct PipeHandle: @unchecked Sendable {
    let handle: HANDLE
}

/// WAIT_OBJECT_0 and INFINITE, which are not imported (they are casts in the SDK's headers)
private let firstObject: DWORD = 0
private let forever = DWORD.max

/// The instances of the pipe that wait for front ends, made and waited for on a thread of their own
private final class PipeAcceptor: @unchecked Sendable {
    private let name: [WCHAR]
    private let descriptor: PSECURITY_DESCRIPTOR
    private let stopEvent: HANDLE
    private let finished = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var first: HANDLE?
    private var waiting: [PipeHandle] = []
    private var isRunning = false

    /// Makes the first instance of the pipe: there is none of another server then
    init(name: String, sid: String) throws {
        let wideName = Array(name.utf16) + [0]
        // The user and the system, nobody else
        let rules = "D:P(A;;GA;;;\(sid))(A;;GA;;;SY)"
        var descriptor: PSECURITY_DESCRIPTOR?
        let converted = rules.withCString(encodedAs: UTF16.self) {
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &descriptor, nil)
        }
        guard converted, let descriptor else {
            throw Server.Failure.cannotListen("the pipe's access rules cannot be made: error \(GetLastError())")
        }
        guard let stopEvent = CreateEventW(nil, true, false, nil) else {
            LocalFree(descriptor)
            throw Server.Failure.cannotListen("CreateEventW: error \(GetLastError())")
        }
        // A second server finds the name taken: Windows refuses the first instance of a pipe that has instances
        guard let first = Self.instance(name: wideName, descriptor: descriptor, first: true) else {
            let error = GetLastError()
            CloseHandle(stopEvent)
            LocalFree(descriptor)
            throw error == DWORD(ERROR_ACCESS_DENIED) ? Server.Failure.alreadyRunning : Server.Failure.cannotListen("CreateNamedPipeW: error \(error)")
        }
        self.name = wideName
        self.descriptor = descriptor
        self.stopEvent = stopEvent
        self.first = first
    }

    /// An instance of the pipe for one front end. Nil when Windows refuses it (GetLastError says why)
    private static func instance(name: [WCHAR], descriptor: PSECURITY_DESCRIPTOR, first: Bool) -> HANDLE? {
        var attributes = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: descriptor, bInheritHandle: false)
        let openMode = DWORD(PIPE_ACCESS_DUPLEX) | DWORD(FILE_FLAG_OVERLAPPED) | (first ? DWORD(FILE_FLAG_FIRST_PIPE_INSTANCE) : 0)
        let pipeMode = DWORD(PIPE_TYPE_BYTE) | DWORD(PIPE_READMODE_BYTE) | DWORD(PIPE_WAIT) | DWORD(PIPE_REJECT_REMOTE_CLIENTS)
        let handle = CreateNamedPipeW(name, openMode, pipeMode, DWORD(PIPE_UNLIMITED_INSTANCES), 65536, 65536, 0, &attributes)
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            return nil
        }
        return handle
    }

    private var isStopped: Bool {
        WaitForSingleObject(self.stopEvent, 0) == firstObject
    }

    /// Waits for front ends until stopped. `onWaiting` (on the acceptor's thread) is told when one is waiting to be taken
    func run(onWaiting: @escaping @Sendable () -> Void) {
        guard let first = self.first else {
            return
        }
        self.first = nil
        self.isRunning = true
        let handed = PipeHandle(handle: first)
        let thread = Thread { [self] in
            var pipe = handed.handle
            while true {
                let outcome = self.connect(pipe)
                if outcome == .stopped {
                    CloseHandle(pipe)
                    break
                }
                // The next front end's instance before this one is handed over: the name is never without one waiting
                var next: HANDLE?
                while next == nil, !self.isStopped {
                    next = Self.instance(name: self.name, descriptor: self.descriptor, first: false)
                    if next == nil {
                        // Out of something for a moment: again in a second
                        WaitForSingleObject(self.stopEvent, 1000)
                    }
                }
                if outcome == .connected, ogura_pipe_client_is_same_user(pipe) {
                    self.lock.withLock {
                        self.waiting.append(PipeHandle(handle: pipe))
                    }
                    onWaiting()
                } else {
                    // Another user's program, or one that went at once
                    DisconnectNamedPipe(pipe)
                    CloseHandle(pipe)
                }
                guard let next else {
                    break
                }
                pipe = next
            }
            self.finished.signal()
        }
        thread.start()
    }

    private enum Outcome {
        case connected
        case failed
        case stopped
    }

    private func connect(_ pipe: HANDLE) -> Outcome {
        guard let event = CreateEventW(nil, true, false, nil) else {
            return self.isStopped ? .stopped : .failed
        }
        let overlapped = UnsafeMutablePointer<OVERLAPPED>.allocate(capacity: 1)
        overlapped.initialize(to: OVERLAPPED())
        overlapped.pointee.hEvent = event
        defer {
            CloseHandle(event)
            overlapped.deallocate()
        }
        if !ConnectNamedPipe(pipe, overlapped) {
            let error = GetLastError()
            if error == DWORD(ERROR_PIPE_CONNECTED) {
                return .connected
            }
            guard error == DWORD(ERROR_IO_PENDING) else {
                return self.isStopped ? .stopped : .failed
            }
        }
        var ignored: DWORD = 0
        let events: [HANDLE?] = [event, self.stopEvent]
        let waited = events.withUnsafeBufferPointer { WaitForMultipleObjects(2, $0.baseAddress, false, forever) }
        guard waited == firstObject else {
            CancelIoEx(pipe, overlapped)
            _ = GetOverlappedResult(pipe, overlapped, &ignored, true)
            return .stopped
        }
        return GetOverlappedResult(pipe, overlapped, &ignored, false) ? .connected : .failed
    }

    /// The front ends waiting to be taken, taken
    func takeWaiting() -> [PipeHandle] {
        self.lock.withLock {
            defer { self.waiting = [] }
            return self.waiting
        }
    }

    /// Stops waiting for front ends, and waits until the thread has closed its instance
    func stop() {
        SetEvent(self.stopEvent)
        if let first = self.first {
            CloseHandle(first)
            self.first = nil
        }
        if self.isRunning, self.finished.wait(timeout: .now() + 5) == .timedOut {
            // Still in use by the thread: left as they are
            return
        }
        CloseHandle(self.stopEvent)
        LocalFree(self.descriptor)
    }
}

/// One front end's instance of the pipe: the bytes it sends, and those to send it, which wait while it does not read
@MainActor
final class Channel {
    private let end: PipeEnd
    private var onReceive: (@MainActor (ArraySlice<UInt8>) -> Void)?
    private var onEnd: (@MainActor () -> Void)?
    private var isStarted = false
    private var isClosed = false

    init(pipe: PipeHandle) {
        self.end = PipeEnd(pipe.handle)
    }

    /// `onReceive` takes the bytes as they come; `onEnd` is told when the other end has gone or the bytes cannot be sent
    func start(onReceive: @escaping @MainActor (ArraySlice<UInt8>) -> Void, onEnd: @escaping @MainActor () -> Void) {
        guard self.end.isUsable else {
            onEnd()
            return
        }
        self.onReceive = onReceive
        self.onEnd = onEnd
        self.isStarted = true
        let end = self.end
        Thread { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while let count = end.read(into: &buffer) {
                guard count > 0 else {
                    continue
                }
                let bytes = Array(buffer.prefix(count))
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.received(bytes)
                    }
                }
            }
            end.readerFinished.signal()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.ended()
                }
            }
        }.start()
        Thread { [weak self] in
            let wrote = end.writeUntilStopped()
            end.writerFinished.signal()
            if !wrote {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.ended()
                    }
                }
            }
        }.start()
    }

    private func received(_ bytes: [UInt8]) {
        guard !self.isClosed else {
            return
        }
        self.onReceive?(bytes[...])
    }

    private func ended() {
        guard !self.isClosed else {
            return
        }
        self.onEnd?()
    }

    func write(_ bytes: [UInt8]) {
        guard !self.isClosed else {
            return
        }
        // A front end that reads nothing does not make the server's memory grow
        guard self.end.enqueue(bytes, limit: 16 * Protocol.longestMessage) else {
            self.onEnd?()
            return
        }
    }

    func close() {
        guard !self.isClosed else {
            return
        }
        self.isClosed = true
        self.end.stop()
        // The threads end at once when stopped: the handles are closed when neither can use them any more
        if !self.isStarted || self.end.readerFinished.wait(timeout: .now() + 5) == .success && self.end.writerFinished.wait(timeout: .now() + 5) == .success {
            self.end.closeHandles()
        }
    }
}

/// The server's end of one instance of the pipe, read and written by threads of their own with overlapped I/O (a handle
/// without it would make a write wait for the pending read)
private final class PipeEnd: @unchecked Sendable {
    private let pipe: HANDLE
    private let stopEvent: HANDLE?
    /// Set when there are bytes to send (resets itself when waited for)
    private let dataEvent: HANDLE?
    private let readEvent: HANDLE?
    private let writeEvent: HANDLE?
    private let lock = NSLock()
    private var unsent: [UInt8] = []
    let readerFinished = DispatchSemaphore(value: 0)
    let writerFinished = DispatchSemaphore(value: 0)

    init(_ pipe: HANDLE) {
        self.pipe = pipe
        self.stopEvent = CreateEventW(nil, true, false, nil)
        self.dataEvent = CreateEventW(nil, false, false, nil)
        self.readEvent = CreateEventW(nil, true, false, nil)
        self.writeEvent = CreateEventW(nil, true, false, nil)
    }

    var isUsable: Bool {
        self.stopEvent != nil && self.dataEvent != nil && self.readEvent != nil && self.writeEvent != nil
    }

    private var isStopped: Bool {
        WaitForSingleObject(self.stopEvent, 0) == firstObject
    }

    /// What came, at least a byte. Nil when the other end has gone, or when stopped
    func read(into buffer: inout [UInt8]) -> Int? {
        guard !self.isStopped else {
            return nil
        }
        let count = buffer.count
        return buffer.withUnsafeMutableBytes { self.transfer(event: self.readEvent, write: false, $0.baseAddress!, count) }
    }

    /// Sends what is given to send until stopped. False when the other end has gone or a write failed
    func writeUntilStopped() -> Bool {
        while true {
            var bytes = self.lock.withLock {
                defer { self.unsent = [] }
                return self.unsent
            }
            if bytes.isEmpty {
                let events: [HANDLE?] = [self.dataEvent, self.stopEvent]
                let waited = events.withUnsafeBufferPointer { WaitForMultipleObjects(2, $0.baseAddress, false, forever) }
                if waited != firstObject {
                    return true
                }
                continue
            }
            var sent = 0
            while sent < bytes.count {
                let count = bytes.count - sent
                let offset = sent
                guard let written = bytes.withUnsafeMutableBytes({ self.transfer(event: self.writeEvent, write: true, $0.baseAddress! + offset, count) }) else {
                    return self.isStopped
                }
                sent += written
            }
        }
    }

    /// False when more than `limit` bytes would wait to be sent
    func enqueue(_ bytes: [UInt8], limit: Int) -> Bool {
        let taken = self.lock.withLock {
            guard self.unsent.count + bytes.count <= limit else {
                return false
            }
            self.unsent += bytes
            return true
        }
        if taken {
            SetEvent(self.dataEvent)
        }
        return taken
    }

    /// One overlapped read or write, waited for until it ends or this end is stopped. Nil when it failed or was stopped
    private func transfer(event: HANDLE?, write: Bool, _ pointer: UnsafeMutableRawPointer, _ count: Int) -> Int? {
        let overlapped = UnsafeMutablePointer<OVERLAPPED>.allocate(capacity: 1)
        overlapped.initialize(to: OVERLAPPED())
        overlapped.pointee.hEvent = event
        defer {
            overlapped.deallocate()
        }
        let done = write
            ? WriteFile(self.pipe, pointer, DWORD(count), nil, overlapped)
            : ReadFile(self.pipe, pointer, DWORD(count), nil, overlapped)
        if !done, GetLastError() != DWORD(ERROR_IO_PENDING) {
            return nil
        }
        var transferred: DWORD = 0
        if !done {
            let events: [HANDLE?] = [event, self.stopEvent]
            let waited = events.withUnsafeBufferPointer { WaitForMultipleObjects(2, $0.baseAddress, false, forever) }
            guard waited == firstObject else {
                CancelIoEx(self.pipe, overlapped)
                _ = GetOverlappedResult(self.pipe, overlapped, &transferred, true)
                return nil
            }
        }
        guard GetOverlappedResult(self.pipe, overlapped, &transferred, false) else {
            return nil
        }
        return Int(transferred)
    }

    func stop() {
        SetEvent(self.stopEvent)
    }

    func closeHandles() {
        for event in [self.stopEvent, self.dataEvent, self.readEvent, self.writeEvent] {
            if let event {
                CloseHandle(event)
            }
        }
        CloseHandle(self.pipe)
    }
}
#endif
