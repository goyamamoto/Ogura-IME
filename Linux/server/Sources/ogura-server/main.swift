import Core
import Foundation
import Glibc
import OguraEngine

// The conversion server: the input methods start it and talk to it on a Unix socket (see OguraEngine/Protocol.swift).
// Usage: ogura-server [--socket <path>] [--gpu]
// The models run on the processor. --gpu (or OGURA_GPU=1) takes the graphics processor when it works, which is not checked
// for right conversions yet.

func report(_ line: String) {
    FileHandle.standardError.write(Data("\(line)\n".utf8))
}

var arguments = CommandLine.arguments.dropFirst()
var path = Server.defaultPath()
var device = ProcessInfo.processInfo.environment["OGURA_GPU"] == "1" ? Startup.Device.automatic : .processor
while let argument = arguments.popFirst() {
    switch argument {
    case "--socket": path = arguments.popFirst()
    case "--gpu": device = .automatic
    case "--probe": exit(Startup.probe() ? 0 : 1)
    default:
        report("usage: ogura-server [--socket <path>] [--gpu]")
        exit(2)
    }
}
guard let path else {
    report("ogura-server: XDG_RUNTIME_DIR is not set")
    exit(1)
}
umask(0o077)
guard let devices = Startup.prepare(device) else {
    report("ogura-server: the system did not let the network be given up")
    exit(1)
}
// Nothing the libraries print is kept: it could hold what is typed
if let null = fopen("/dev/null", "w") {
    dup2(fileno(null), STDOUT_FILENO)
    if ProcessInfo.processInfo.environment["OGURA_DEBUG"] == nil {
        dup2(fileno(null), STDERR_FILENO)
    }
}
let server = MainActor.assumeIsolated {
    var options = Engine.Options()
    // Without a device llama.cpp cannot open a model
    options.usesZenzai = !devices.isEmpty
    let server = Server(engine: Engine(options: options), path: path)
    // No input method connected for a while: it has gone, and the server ends as on a signal
    server.onIdle = {
        server.stop()
        exit(0)
    }
    return server
}
do {
    try MainActor.assumeIsolated { try server.start() }
} catch Server.Failure.alreadyRunning {
    exit(0)
} catch {
    report("ogura-server: \(error)")
    exit(1)
}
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
dispatchMain()
