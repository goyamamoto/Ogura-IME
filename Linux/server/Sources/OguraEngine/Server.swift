import Core
import Foundation

/// Serves the inputs of one user's apps on a Unix socket (on Windows a named pipe) only that user can open. Everything about
/// an input happens on the main actor, one request after another, as the Mac app's does; conversions made while typing run
/// on their own thread (see `BackgroundConversionScheduler`). How the bytes travel is the system's (`Listener`, `Channel`:
/// UnixSocketTransport.swift, NamedPipeTransport.swift); what they say is the same everywhere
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
    private let lock: Int32?
    private var listener: Listener?
    private var idleTimer: (any DispatchSourceTimer)?
    private var connections: [ObjectIdentifier: Connection] = [:]
    /// Called once when no front end has been connected for the idle time, from its start or since the last one went
    public var onIdle: (@MainActor () -> Void)?

    /// `path`: the socket's path, on Windows the pipe's name. `lock` (Linux): the one-server lock of `path` taken already
    /// (see `takeLock`), else `start` takes it. On Windows the lock is `ServerLock`'s, which ogura-server takes first
    public init(engine: Engine, path: String, idleTime: TimeInterval = Server.defaultIdleTime, lock: Int32? = nil) {
        self.engine = engine
        self.path = path
        self.idleTime = idleTime
        self.lock = lock
    }

    #if os(Linux)
    /// Takes the one-server lock of `path` before the server is made, for a start that takes long (the GPU's check of
    /// `--gpu`): a server the front end starts again meanwhile finds it held and ends at once, without checking the GPU
    /// too. Nil when another server holds it
    public static func takeLock(path: String) -> Int32? {
        Listener.takeLock(path: path)
    }
    #endif

    /// The socket's place: in the user's runtime folder, which only the user can enter. On Windows the pipe of the user
    public static func defaultPath() -> String? {
        Listener.defaultPath()
    }

    public func start() throws {
        #if os(Linux)
        let listener = Listener(path: self.path, lock: self.lock)
        #else
        let listener = Listener(path: self.path)
        #endif
        try listener.start { [weak self] channel in
            self?.accepted(channel)
        }
        self.listener = listener
        // The front end that started the server connects within moments; one that went before it did leaves no one
        self.waitForIdleness()
    }

    public func stop() {
        // Accepting no more first: the last connection closed then does not wait for idleness again
        self.listener?.stopAccepting()
        for connection in self.connections.values {
            connection.close()
        }
        self.connections = [:]
        self.idleTimer?.cancel()
        self.idleTimer = nil
        self.listener?.close()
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
                self.listener?.acceptWaiting()
                if self.connections.isEmpty {
                    self.onIdle?()
                }
            }
        }
        timer.resume()
        self.idleTimer = timer
    }

    private func accepted(_ channel: Channel) {
        self.idleTimer?.cancel()
        self.idleTimer = nil
        let connection = Connection(channel: channel, engine: self.engine)
        let key = ObjectIdentifier(connection)
        connection.onClose = { [weak self] in
            guard let self else {
                return
            }
            self.connections[key] = nil
            if self.connections.isEmpty, self.listener?.isAccepting == true {
                self.waitForIdleness()
            }
        }
        self.connections[key] = connection
        StartLog.first("first connection accepted")
        connection.start()
    }
}

/// One front end's connection and its inputs
@MainActor
private final class Connection {
    private let channel: Channel
    private let engine: Engine
    var onClose: (@MainActor () -> Void)?
    private var reader = MessageReader()
    private var inputs: [String: Input] = [:]
    private var greeted = false
    private var isClosed = false

    init(channel: Channel, engine: Engine) {
        self.channel = channel
        self.engine = engine
    }

    func start() {
        self.channel.start(
            onReceive: { [weak self] bytes in
                self?.received(bytes)
            },
            onEnd: { [weak self] in
                self?.close()
            }
        )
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
        self.channel.close()
        self.engine.scheduleLearningDataCommit()
        self.onClose?()
    }

    private func received(_ bytes: ArraySlice<UInt8>) {
        guard !self.isClosed else {
            return
        }
        self.reader.append(bytes)
        do {
            while let message = try self.reader.next() {
                self.answer(message)
                if self.isClosed {
                    return
                }
            }
        } catch {
            self.close()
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
            if let settings = request.settings {
                self.engine.apply(settings)
            }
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
        StartLog.first("first \(request.kind) answered")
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
        self.channel.write(MessageReader.frame(message))
    }
}
