#if os(Linux)
import Foundation
import Glibc
import LinuxSupport

/// The server's Unix socket, which only the user can open (Windows: NamedPipeTransport.swift)
@MainActor
final class Listener {
    private let path: String
    private var listener: Int32 = -1
    private var lock: Int32 = -1
    private var acceptSource: (any DispatchSourceRead)?
    private var onAccept: (@MainActor (Channel) -> Void)?

    /// `lock`: the one-server lock of `path` taken already (see `takeLock`), else `start` takes it
    init(path: String, lock: Int32? = nil) {
        self.path = path
        self.lock = lock ?? -1
    }

    /// Takes the one-server lock of `path` (the file `<path>.lock`, held while the process lives), making its folder. Nil
    /// when another server holds it or it cannot be made
    static func takeLock(path: String) -> Int32? {
        let directory = (path as NSString).deletingLastPathComponent
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else {
            return nil
        }
        let lock = open("\(path).lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else {
            return nil
        }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            Glibc.close(lock)
            return nil
        }
        return lock
    }

    /// The socket's place: in the user's runtime folder, which only the user can enter
    static func defaultPath() -> String? {
        guard let runtime = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], runtime.hasPrefix("/") else {
            return nil
        }
        return "\(runtime)/ogura/engine.sock"
    }

    var isAccepting: Bool {
        self.acceptSource?.isCancelled == false
    }

    func start(onAccept: @escaping @MainActor (Channel) -> Void) throws {
        let directory = (self.path as NSString).deletingLastPathComponent
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else {
            throw Server.Failure.cannotListen("\(directory): \(String(cString: strerror(errno)))")
        }
        // One server at a time: the lock goes with the process, so a socket left behind is not in the way
        if self.lock < 0 {
            self.lock = open("\(self.path).lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard self.lock >= 0, flock(self.lock, LOCK_EX | LOCK_NB) == 0 else {
                throw Server.Failure.alreadyRunning
            }
        }
        unlink(self.path)
        self.listener = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue) | Int32(SOCK_CLOEXEC.rawValue) | Int32(SOCK_NONBLOCK.rawValue), 0)
        guard self.listener >= 0 else {
            throw Server.Failure.cannotListen(String(cString: strerror(errno)))
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(self.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw Server.Failure.cannotListen("the path is too long")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(self.listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(self.path, 0o600) == 0, listen(self.listener, 16) == 0 else {
            throw Server.Failure.cannotListen(String(cString: strerror(errno)))
        }
        self.onAccept = onAccept
        let source = DispatchSource.makeReadSource(fileDescriptor: self.listener, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.acceptWaiting()
            }
        }
        source.resume()
        self.acceptSource = source
    }

    func stopAccepting() {
        self.acceptSource?.cancel()
    }

    /// After the connections are closed
    func close() {
        unlink(self.path)
    }

    /// Takes the front ends that are waiting
    func acceptWaiting() {
        while true {
            let descriptor = accept4(self.listener, nil, nil, Int32(SOCK_CLOEXEC.rawValue) | Int32(SOCK_NONBLOCK.rawValue))
            guard descriptor >= 0 else {
                return
            }
            guard ogura_peer_user(descriptor) == Int64(getuid()) else {
                Glibc.close(descriptor)
                continue
            }
            self.onAccept?(Channel(descriptor: descriptor))
        }
    }
}

/// One front end's socket: the bytes it sends, and those to send it, which wait while it does not read
@MainActor
final class Channel {
    private let descriptor: Int32
    private var source: (any DispatchSourceRead)?
    private var writeSource: (any DispatchSourceWrite)?
    private var unsent: [UInt8] = []
    private var onReceive: (@MainActor (ArraySlice<UInt8>) -> Void)?
    private var onEnd: (@MainActor () -> Void)?
    private var isClosed = false

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// `onReceive` takes the bytes as they come; `onEnd` is told when the other end has gone or the bytes cannot be sent
    func start(onReceive: @escaping @MainActor (ArraySlice<UInt8>) -> Void, onEnd: @escaping @MainActor () -> Void) {
        self.onReceive = onReceive
        self.onEnd = onEnd
        let descriptor = self.descriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.read()
            }
        }
        // The descriptor is closed once nothing watches it any more
        source.setCancelHandler {
            Glibc.close(descriptor)
        }
        source.resume()
        self.source = source
    }

    func close() {
        guard !self.isClosed else {
            return
        }
        self.isClosed = true
        self.writeSource?.cancel()
        self.source?.cancel()
    }

    private func read() {
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        while !self.isClosed {
            let count = Glibc.read(self.descriptor, &bytes, bytes.count)
            if count < 0, errno == EAGAIN || errno == EINTR {
                break
            }
            guard count > 0 else {
                self.onEnd?()
                return
            }
            self.onReceive?(bytes.prefix(count))
        }
    }

    func write(_ bytes: [UInt8]) {
        guard !self.isClosed else {
            return
        }
        self.unsent += bytes
        self.write()
    }

    private func write() {
        while !self.unsent.isEmpty {
            let count = Glibc.send(self.descriptor, self.unsent, self.unsent.count, Int32(MSG_NOSIGNAL))
            if count < 0, errno == EAGAIN {
                self.writeWhenPossible()
                return
            }
            if count < 0, errno == EINTR {
                continue
            }
            guard count > 0 else {
                self.onEnd?()
                return
            }
            self.unsent.removeFirst(count)
        }
        self.writeSource?.cancel()
        self.writeSource = nil
    }

    private func writeWhenPossible() {
        guard self.writeSource == nil else {
            return
        }
        // A front end that reads nothing does not make the server's memory grow
        guard self.unsent.count < 16 * Protocol.longestMessage else {
            self.onEnd?()
            return
        }
        let source = DispatchSource.makeWriteSource(fileDescriptor: self.descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.write()
            }
        }
        source.resume()
        self.writeSource = source
    }
}
#endif
