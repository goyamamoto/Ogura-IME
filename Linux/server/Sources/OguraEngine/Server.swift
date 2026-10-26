import Core
import Foundation
import Glibc
import LinuxSupport

/// Serves the inputs of one user's apps on a Unix socket only that user can open. Everything about an input happens on
/// the main actor, one request after another, as the Mac app's does; conversions made while typing run on their own
/// thread (see `BackgroundConversionScheduler`)
@MainActor
public final class Server {
    public enum Failure: Error, CustomStringConvertible {
        case cannotListen(String)
        case alreadyRunning

        public var description: String {
            switch self {
            case .cannotListen(let reason): "cannot listen: \(reason)"
            case .alreadyRunning: "another server is running"
            }
        }
    }

    /// How long no front end may be connected before the server is idle (see `onIdle`). The front ends stay connected
    /// while they live, so none for this long means the input method has gone: the session ended without a signal
    /// reaching the server (an input method started from an X session's scripts is not stopped with the session)
    public static let defaultIdleTime: TimeInterval = 5 * 60

    private let engine: Engine
    private let path: String
    private let idleTime: TimeInterval
    private var listener: Int32 = -1
    private var lock: Int32 = -1
    private var acceptSource: (any DispatchSourceRead)?
    private var idleTimer: (any DispatchSourceTimer)?
    private var connections: [Int32: Connection] = [:]
    /// Called once when no front end has been connected for the idle time, from its start or since the last one went
    public var onIdle: (@MainActor () -> Void)?

    public init(engine: Engine, path: String, idleTime: TimeInterval = Server.defaultIdleTime) {
        self.engine = engine
        self.path = path
        self.idleTime = idleTime
    }

    /// The socket's place: in the user's runtime folder, which only the user can enter
    public static func defaultPath() -> String? {
        guard let runtime = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], runtime.hasPrefix("/") else {
            return nil
        }
        return "\(runtime)/ogura/engine.sock"
    }

    public func start() throws {
        let directory = (self.path as NSString).deletingLastPathComponent
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else {
            throw Failure.cannotListen("\(directory): \(String(cString: strerror(errno)))")
        }
        // One server at a time: the lock goes with the process, so a socket left behind is not in the way
        self.lock = open("\(self.path).lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard self.lock >= 0, flock(self.lock, LOCK_EX | LOCK_NB) == 0 else {
            throw Failure.alreadyRunning
        }
        unlink(self.path)
        self.listener = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue) | Int32(SOCK_CLOEXEC.rawValue) | Int32(SOCK_NONBLOCK.rawValue), 0)
        guard self.listener >= 0 else {
            throw Failure.cannotListen(String(cString: strerror(errno)))
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(self.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw Failure.cannotListen("the path is too long")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(self.listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(self.path, 0o600) == 0, listen(self.listener, 16) == 0 else {
            throw Failure.cannotListen(String(cString: strerror(errno)))
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: self.listener, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.accept()
            }
        }
        source.resume()
        self.acceptSource = source
        // The front end that started the server connects within moments; one that went before it did leaves no one
        self.waitForIdleness()
    }

    public func stop() {
        // Accepting no more first: the last connection closed then does not wait for idleness again
        self.acceptSource?.cancel()
        for connection in self.connections.values {
            connection.close()
        }
        self.connections = [:]
        self.idleTimer?.cancel()
        self.idleTimer = nil
        unlink(self.path)
        self.engine.commitLearningData()
    }

    private func waitForIdleness() {
        self.idleTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + self.idleTime)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }
                self.idleTimer?.cancel()
                self.idleTimer = nil
                // A front end waiting to be accepted is one connected
                self.accept()
                if self.connections.isEmpty {
                    self.onIdle?()
                }
            }
        }
        timer.resume()
        self.idleTimer = timer
    }

    private func accept() {
        while true {
            let descriptor = accept4(self.listener, nil, nil, Int32(SOCK_CLOEXEC.rawValue) | Int32(SOCK_NONBLOCK.rawValue))
            guard descriptor >= 0 else {
                return
            }
            guard ogura_peer_user(descriptor) == Int64(getuid()) else {
                Glibc.close(descriptor)
                continue
            }
            self.idleTimer?.cancel()
            self.idleTimer = nil
            self.connections[descriptor] = Connection(descriptor: descriptor, engine: self.engine) { [weak self] in
                guard let self else {
                    return
                }
                self.connections[descriptor] = nil
                if self.connections.isEmpty, self.acceptSource?.isCancelled == false {
                    self.waitForIdleness()
                }
            }
        }
    }
}

/// One front end's connection and its inputs
@MainActor
private final class Connection {
    private let descriptor: Int32
    private let engine: Engine
    private let onClose: @MainActor () -> Void
    private var source: (any DispatchSourceRead)?
    private var writeSource: (any DispatchSourceWrite)?
    private var reader = MessageReader()
    private var unsent: [UInt8] = []
    private var inputs: [String: Input] = [:]
    private var greeted = false
    private var isClosed = false

    init(descriptor: Int32, engine: Engine, onClose: @escaping @MainActor () -> Void) {
        self.descriptor = descriptor
        self.engine = engine
        self.onClose = onClose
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
        for input in self.inputs.values {
            input.onUpdate = nil
            input.session.deactivate()
        }
        self.inputs = [:]
        self.writeSource?.cancel()
        self.source?.cancel()
        self.engine.scheduleLearningDataCommit()
        self.onClose()
    }

    private func read() {
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        while !self.isClosed {
            let count = Glibc.read(self.descriptor, &bytes, bytes.count)
            if count < 0, errno == EAGAIN || errno == EINTR {
                break
            }
            guard count > 0 else {
                self.close()
                return
            }
            self.reader.append(bytes.prefix(count))
            do {
                while let message = try self.reader.next() {
                    self.answer(message)
                    if self.isClosed {
                        return
                    }
                }
            } catch {
                self.close()
                return
            }
        }
    }

    private func answer(_ message: Data) {
        guard let request = try? JSONDecoder().decode(Request.self, from: message) else {
            self.send(Reply(error: "the request cannot be read"))
            return
        }
        guard self.greeted || request.kind == .hello else {
            self.send(Reply(id: request.id, error: "hello comes first"))
            return
        }
        var reply: Reply
        switch request.kind {
        case .hello:
            guard request.version == Protocol.version else {
                self.send(Reply(id: request.id, error: "version \(Protocol.version) is spoken here"))
                return
            }
            self.greeted = true
            reply = Reply()
        case .settings:
            request.settings?.apply()
            reply = Reply()
        case .close:
            if let context = request.context, let input = self.inputs.removeValue(forKey: context) {
                input.onUpdate = nil
                input.session.deactivate()
                self.engine.scheduleLearningDataCommit()
            }
            reply = Reply()
        case .key, .focusIn, .focusOut, .commit, .pick, .mode:
            guard let context = request.context else {
                self.send(Reply(id: request.id, error: "no context"))
                return
            }
            reply = self.answer(request, for: self.input(context))
        }
        reply.id = request.id
        reply.context = request.context
        self.send(reply)
    }

    private func answer(_ request: Request, for input: Input) -> Reply {
        switch request.kind {
        case .key:
            guard let key = request.key else {
                return Reply(handled: false, error: "no key")
            }
            return input.handle(key, surrounding: request.surrounding)
        case .focusOut, .commit:
            return input.commit()
        case .pick:
            return input.pick(row: request.row ?? 0)
        case .mode:
            return input.setMode(request.mode ?? .japanese)
        case .focusIn, .hello, .close, .settings:
            return Reply(view: input.view())
        }
    }

    private func input(_ context: String) -> Input {
        if let input = self.inputs[context] {
            return input
        }
        let input = self.engine.makeInput()
        input.onUpdate = { [weak self] reply in
            var reply = reply
            reply.context = context
            self?.send(reply)
        }
        self.inputs[context] = input
        return input
    }

    private func send(_ reply: Reply) {
        guard !self.isClosed, let message = try? JSONEncoder().encode(reply) else {
            return
        }
        self.unsent += MessageReader.frame(message)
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
                self.close()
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
            self.close()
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
