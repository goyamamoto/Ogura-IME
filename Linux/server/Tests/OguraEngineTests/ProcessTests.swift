// The process's limits are Linux's (seccomp, the processors' affinity): Windows has none of its own yet
#if os(Linux)
import Foundation
import Glibc
import LinuxSupport
import Testing

@Suite("サーバのプロセス自身の制限")
struct ProcessTests {
    @Test("通信を手放すと、どのスレッドからもネットワークのソケットは作れず、Unix のソケットは作れる")
    func networkIsGivenUp() async {
        await #expect(processExitsWith: .success) {
            let stream = Int32(SOCK_STREAM.rawValue), datagram = Int32(SOCK_DGRAM.rawValue)
            // A thread that is there before
            let go = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var refused = false
            let thread = Thread {
                go.wait()
                refused = socket(AF_INET, stream, 0) < 0 && errno == EACCES
                done.signal()
            }
            thread.start()
            guard ogura_forbid_network() else {
                exit(2)
            }
            go.signal()
            done.wait()
            guard refused else {
                exit(3)
            }
            for family in [AF_INET, AF_INET6, AF_NETLINK, AF_PACKET] {
                for kind in [stream, datagram] where socket(family, kind, 0) >= 0 {
                    exit(4)
                }
            }
            guard socket(AF_UNIX, stream, 0) >= 0 else {
                exit(5)
            }
            // What it starts is kept to the same
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            child.arguments = ["-c", "import socket\ntry:\n    socket.socket()\nexcept PermissionError:\n    raise SystemExit(0)\nraise SystemExit(1)"]
            try child.run()
            child.waitUntilExit()
            exit(child.terminationStatus == 0 ? 0 : 6)
        }
    }

    @Test("モデルのスレッドは、コアの数と上限を超えず、llama.cpp に伝わる")
    func threadsHaveCores() async {
        await #expect(processExitsWith: .success) {
            let threads = ogura_choose_threads(2)
            var allowed = cpu_set_t()
            guard (1 ... 2).contains(threads), String(cString: getenv("OMP_THREAD_LIMIT")) == "\(threads)",
                  sched_getaffinity(0, MemoryLayout<cpu_set_t>.size, &allowed) == 0 else {
                exit(2)
            }
            let processors = withUnsafeBytes(of: &allowed) { $0.reduce(0) { $0 + $1.nonzeroBitCount } }
            exit((1 ... 3).contains(processors) ? 0 : 3)
        }
    }

    @Test("使う人が決めたスレッドの数は変えない")
    func chosenThreadsStay() async {
        await #expect(processExitsWith: .success) {
            setenv("OMP_THREAD_LIMIT", "7", 1)
            _ = ogura_choose_threads(2)
            exit(String(cString: getenv("OMP_THREAD_LIMIT")) == "7" ? 0 : 2)
        }
    }
}
#endif
