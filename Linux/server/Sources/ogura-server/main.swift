import Core
import Foundation
#if os(Windows)
import WinSDK
#else
import Glibc
#endif
import OguraEngine

// The conversion server: the input methods start it and talk to it on a Unix socket (see OguraEngine/Protocol.swift).
// Usage: ogura-server [--socket <path>] [--gpu]
//        ogura-server --check   (Windows) loads the program, its libraries and the models' runtime, says so and ends
// The models run on the processor. --gpu (or OGURA_GPU=1) puts the language models on the graphics processor when a check
// in a process of its own finds it real, right and faster (see Startup.probe), and says in one line which it took.
//
// On Windows the socket is a named pipe (\\.\pipe\ogura-engine-<the user's SID>, OGURA_PIPE or --pipe <name> another),
// the models run on the processor only (--gpu is ignored, with the line saying so), and what the server and the libraries
// print stays on the console it runs in. The text service starts it with no console at all: then what is printed goes
// nowhere.

#if os(Windows)
/// A process started without a console (DETACHED_PROCESS) has no standard output or error, and Foundation's FileHandle
/// traps writing to them: both go to NUL instead, as on Linux to /dev/null. A console, a file or a pipe given is kept
func standardStreamsToNullWhereMissing() {
    for (id, stream) in [(STD_OUTPUT_HANDLE, stdout), (STD_ERROR_HANDLE, stderr)] {
        let handle = GetStdHandle(id)
        guard handle == nil || handle == INVALID_HANDLE_VALUE || GetFileType(handle) == DWORD(FILE_TYPE_UNKNOWN) else {
            continue
        }
        var reopened: UnsafeMutablePointer<FILE>?
        guard freopen_s(&reopened, "NUL", "w", stream) == 0 else {
            continue
        }
        SetStdHandle(id, HANDLE(bitPattern: _get_osfhandle(_fileno(stream))))
    }
}
// Before anything is written, FileHandle's included (it takes the handles when first used)
standardStreamsToNullWhereMissing()
#endif
StartLog.note("main")

func report(_ line: String) {
    FileHandle.standardError.write(Data("\(line)\n".utf8))
}

var arguments = CommandLine.arguments.dropFirst()
var path = Server.defaultPath()
var device = ProcessInfo.processInfo.environment["OGURA_GPU"] == "1" ? Startup.Device.automatic : .processor
while let argument = arguments.popFirst() {
    switch argument {
    #if os(Windows)
    case "--pipe": path = arguments.popFirst()
    #else
    case "--socket": path = arguments.popFirst()
    #endif
    case "--gpu": device = .automatic
    case "--probe": exit(Startup.probe() ? 0 : 1)
    #if os(Windows)
    // For the installer: Windows checks a new program and its libraries the first time they run, which took 15 s and more
    // after an install; run once here, the first start in an app is quick, and
    // a program Windows does not let run is found at the install. Touches no user data, no pipe, no lock, no network
    case "--check":
        let devices = Startup.prepare(.processor, forbidNetwork: false) ?? []
        print("ogura-server: runs here; the models' runtime has \(devices.count) device(s)")
        exit(0)
    #endif
    default:
        #if os(Windows)
        report("usage: ogura-server [--pipe <name>] | --check")
        #else
        report("usage: ogura-server [--socket <path>] [--gpu]")
        #endif
        exit(2)
    }
}
#if os(Windows)
guard let path else {
    report("ogura-server: the user this process runs as cannot be told")
    exit(1)
}
// One server at a time, decided before any of the start-up's work: every app where the input method is chosen starts a
// server when it finds none, at about the same moment, and each would load the engine (ServerLock.swift)
switch ServerLock.take(pipe: path) {
case .taken:
    StartLog.note("lock taken")
case .held:
    StartLog.note("lock held by another server: exit")
    exit(0)
case .unavailable(let error):
    // The pipe's own check still keeps a second server from listening
    StartLog.note("no lock (error \(error)): the pipe decides")
}
#else
guard let path else {
    report("ogura-server: XDG_RUNTIME_DIR is not set")
    exit(1)
}
umask(0o077)
// The GPU's check takes seconds: the lock first, so that a server the front end starts again meanwhile ends at once
let lock = device == .automatic ? Server.takeLock(path: path) : nil
if device == .automatic, lock == nil {
    exit(0)
}
#endif
guard let devices = Startup.prepare(device) else {
    StartLog.note("prepare failed")
    report("ogura-server: the system did not let the network be given up")
    exit(1)
}
if let note = Startup.graphicsNote {
    report("ogura-server: \(note)")
}
#if !os(Windows)
// Nothing the libraries print is kept: it could hold what is typed
if let null = fopen("/dev/null", "w") {
    dup2(fileno(null), STDOUT_FILENO)
    if ProcessInfo.processInfo.environment["OGURA_DEBUG"] == nil {
        dup2(fileno(null), STDERR_FILENO)
    }
}
#endif
StartLog.note("prepared: devices \(devices.count)")
let server = MainActor.assumeIsolated {
    var options = Engine.Options()
    // Without a device llama.cpp cannot open a model
    options.usesZenzai = !devices.isEmpty
    let engine = Engine(options: options)
    StartLog.note("engine made")
    #if os(Windows)
    // The lock is ServerLock's, taken above
    let server = Server(engine: engine, path: path)
    #else
    let server = Server(engine: engine, path: path, lock: lock)
    #endif
    // No input method connected for a while: it has gone, and the server ends as on a signal
    server.onIdle = {
        server.stop()
        exit(0)
    }
    return server
}
do {
    try MainActor.assumeIsolated { try server.start() }
    StartLog.note("listening")
} catch Server.Failure.alreadyRunning {
    StartLog.note("another server listens: exit")
    exit(0)
} catch {
    report("ogura-server: \(error)")
    exit(1)
}
#if os(Windows)
// The learning data is written when the console's session ends: Ctrl+C, the window closed, signing out, shutting down
MainActor.assumeIsolated {
    ConsoleEnd.onEnd {
        server.stop()
        exit(0)
    }
}
#else
// The learning data is written when the session ends
var signals: [any DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT, SIGHUP] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        MainActor.assumeIsolated { server.stop() }
        exit(0)
    }
    source.resume()
    signals.append(source)
}
#endif
dispatchMain()
