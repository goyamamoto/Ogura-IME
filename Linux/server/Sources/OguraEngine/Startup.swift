import Foundation
import LinuxSupport

/// What a process using the engine does first: it gives up the network, and gets the models something to run on
public enum Startup {
    public enum Device: Sendable, Equatable {
        case processor
        /// The graphics processor too
        case graphics
        /// The graphics processor when it works (see `graphicsWorks`)
        case automatic
    }

    /// How many threads the models run with at most. Each more helps less: 1 takes 164 ms a key, 2 99, 3 72, 4 60, 5 52 and 6
    /// 47 (measured with genmai in a virtual machine on an Apple silicon Mac)
    private static let mostThreads: Int32 = 6

    /// Where llama.cpp's libraries for the processor and the GPU are, when they are apart
    static func backendsDirectory() -> String {
        ProcessInfo.processInfo.environment["OGURA_BACKENDS"] ?? "/usr/lib/ogura/backends"
    }

    /// Returns the devices the models can run on: none without llama.cpp, nil when the system did not let the network be
    /// given up
    public static func prepare(_ device: Device, forbidNetwork: Bool = true, executable: String = "/proc/self/exe") -> [String]? {
        // The converter asks for as many threads as the computer has processors, less one or two. A thread without a core of
        // its own holds up the others (six threads on five processors are slower than three)
        _ = ogura_choose_threads(ProcessInfo.processInfo.environment["OGURA_THREADS"].flatMap(Int32.init) ?? Self.mostThreads)
        ogura_silence_llama()
        let graphics = switch device {
        case .processor: false
        case .graphics: true
        case .automatic: Self.graphicsWorks(executable: executable)
        }
        if forbidNetwork, !ogura_forbid_network() {
            return nil
        }
        return Self.load(graphics: graphics)
    }

    private static func load(graphics: Bool) -> [String] {
        let count = ogura_load_backends(Self.backendsDirectory(), graphics)
        return (0 ..< max(0, Int(count))).compactMap { index in
            ogura_backend_device_name(Int32(index)).map { String(cString: $0) }
        }
    }

    /// Whether the models run on the graphics processor here: tried in a process of its own, which a driver may crash or
    /// hang without harm to this one (NVIDIA's and Mesa's together are known to)
    private static func graphicsWorks(executable: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable).resolvingSymlinksInPath()
        process.arguments = ["--probe"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        guard (try? process.run()) != nil else {
            return false
        }
        guard ended.wait(timeout: .now() + 10) == .success else {
            process.terminate()
            return false
        }
        return process.terminationReason == .exit && process.terminationStatus == 0
    }

    /// In the process of its own: loads the libraries, and takes the graphics processor when it is a real one. A processor
    /// made to look like one (llvmpipe) would be slower than the processor itself
    public static func probe() -> Bool {
        ogura_silence_llama()
        let devices = Self.load(graphics: true)
        return devices.contains { name in
            !["llvmpipe", "lavapipe", "SwiftShader", "softpipe"].contains { name.localizedCaseInsensitiveContains($0) }
        } && devices.count > 1 && !devices.contains { $0.localizedCaseInsensitiveContains("llvmpipe") }
    }
}
