import Core
import Foundation
#if os(Linux)
import Glibc
#endif
import KanaKanjiConverterModuleWithDefaultDictionary
import LinuxSupport

/// What a process using the engine does first: it gives up the network, and gets the models something to run on
public enum Startup {
    public enum Device: Sendable, Equatable {
        /// The processor alone (the default)
        case processor
        /// The graphics processor for the language models when the check in a process of its own passes (see `probe`),
        /// else the processor (`--gpu`, `OGURA_GPU=1`)
        case automatic
    }

    /// How many threads the models run with at most. Each more helps less: 1 takes 164 ms a key, 2 99, 3 72, 4 60, 5 52 and 6
    /// 47 (measured with genmai in a virtual machine on an Apple silicon Mac)
    private static let mostThreads: Int32 = 6

    /// Where llama.cpp's libraries for the processor and the GPU are, when they are apart. On Windows next to the program,
    /// where Windows looks for the libraries a program needs
    static func backendsDirectory() -> String {
        #if os(Windows)
        ProcessInfo.processInfo.environment["OGURA_BACKENDS"] ?? AppContainer.programDirectoryURL().path
        #else
        ProcessInfo.processInfo.environment["OGURA_BACKENDS"] ?? "/usr/lib/ogura/backends"
        #endif
    }

    /// What `prepare` decided about the GPU, one line for a log: nil when the processor was asked for
    nonisolated(unsafe) public private(set) static var graphicsNote: String?

    /// Whether the language models compute on the GPU (see `ZenzaiGraphics`)
    nonisolated(unsafe) public private(set) static var computesOnGraphics = false

    /// Returns the devices the models can run on: none without llama.cpp, nil when the system did not let the network be
    /// given up
    public static func prepare(_ device: Device, forbidNetwork: Bool = true, executable: String = "/proc/self/exe") -> [String]? {
        // The converter asks for as many threads as the computer has processors, less one or two. A thread without a core of
        // its own holds up the others (six threads on five processors are slower than three)
        _ = ogura_choose_threads(ProcessInfo.processInfo.environment["OGURA_THREADS"].flatMap(Int32.init) ?? Self.mostThreads)
        ogura_silence_llama()
        #if os(Windows)
        // Not yet on Windows: the graphics processor is not tried. Nor does the server give the network up itself
        // (ogura_forbid_network): the install's firewall rules block every connection of the installed program instead
        // (Windows/installer/install.ps1). --gpu (OGURA_GPU=1) is ignored, with the note saying so: no GPU build of
        // llama.cpp is shipped for Windows, and a server that ended at the setting would leave the apps without conversion
        Self.say("on Windows the models run on the processor only: the graphics processor is not tried yet")
        if device == .automatic {
            Self.graphicsNote = "typing on the processor: \(Self.windowsGraphicsReason)"
        }
        if forbidNetwork, !ogura_forbid_network() {
            Self.say("on Windows the server does not give the network up itself: the firewall rules of the install (Ogura conversion server) block its connections")
        }
        return Self.load(graphics: false)
        #else
        var probe: ProbeResult?
        if device == .automatic {
            probe = Self.graphicsWorks(executable: executable)
        }
        if forbidNetwork, !ogura_forbid_network() {
            return nil
        }
        let graphics = probe?.verdict == .usable
        let devices = Self.load(graphics: graphics)
        if let probe {
            if graphics, devices.count > 1 {
                // Every layer of the typing's models on the GPU, from their first load on
                ZenzaiGraphics.everyLayer = true
                Self.computesOnGraphics = true
                Self.graphicsNote = "typing on the GPU (llama.cpp's devices: \(devices.joined(separator: ", "))): the check's long sentence \(probe.graphicsMilliseconds) ms there, \(probe.processorMilliseconds) ms on the processor"
            } else {
                Self.graphicsNote = "typing on the processor: \(graphics ? "llama.cpp has no GPU" : probe.verdict.reason)"
            }
        }
        return devices
        #endif
    }

    #if os(Windows)
    /// Why `--gpu` is not taken on Windows, in the note and the probe's line
    static let windowsGraphicsReason = "the GPU is not tried on Windows"

    /// A line on the standard error (which the server keeps on Windows: the console it was started from, or NUL when the
    /// text service started it without one)
    private static func say(_ line: String) {
        FileHandle.standardError.write(Data("ogura: \(line)\n".utf8))
    }
    #endif

    private static func load(graphics: Bool) -> [String] {
        let count = ogura_load_backends(Self.backendsDirectory(), graphics)
        return (0 ..< max(0, Int(count))).compactMap { index in
            ogura_backend_device_name(Int32(index)).map { String(cString: $0) }
        }
    }

    /// What the probe's process (`--probe`) found, the word of its one line on the standard output
    public enum ProbeVerdict: String, Sendable {
        case usable
        case noRealGPU = "no-real-gpu"
        case wrongValues = "wrong-values"
        case slower
        case timedOut = "timed-out"
        /// It ended otherwise: a crash, or no line
        case failed

        /// The fixed text logged for it
        public var reason: String {
            switch self {
            case .usable: "the GPU is usable"
            case .noRealGPU: "the GPU check found no real GPU"
            case .wrongValues: "the GPU check found wrong values"
            case .slower: "the GPU check found the GPU not fast enough against the processor"
            case .timedOut: "the GPU check timed out"
            case .failed: "the GPU check failed"
            }
        }
    }

    /// The probe's verdict, and the long sentence's time on each device (-1 when not measured)
    public struct ProbeResult: Sendable, Equatable {
        public var verdict = ProbeVerdict.failed
        public var graphicsMilliseconds = -1
        public var processorMilliseconds = -1

        /// The probe's line: `ogura-probe <verdict> <GPU ms> <processor ms>`
        var line: String {
            "ogura-probe \(self.verdict.rawValue) \(self.graphicsMilliseconds) \(self.processorMilliseconds)"
        }

        init(verdict: ProbeVerdict = .failed, graphicsMilliseconds: Int = -1, processorMilliseconds: Int = -1) {
            self.verdict = verdict
            self.graphicsMilliseconds = graphicsMilliseconds
            self.processorMilliseconds = processorMilliseconds
        }

        /// The line read back; failed when it is not one
        init(line: String) {
            let fields = line.split(separator: " ")
            guard fields.count == 4, fields[0] == "ogura-probe", let verdict = ProbeVerdict(rawValue: String(fields[1])),
                  let graphics = Int(fields[2]), let processor = Int(fields[3]) else {
                return
            }
            self.verdict = verdict
            self.graphicsMilliseconds = graphics
            self.processorMilliseconds = processor
        }
    }

    /// With `OGURA_GPU_CHECK=any` a software GPU passes the probe too, however slow: for tests in a virtual machine
    static var anyGraphics: Bool {
        ProcessInfo.processInfo.environment["OGURA_GPU_CHECK"] == "any"
    }

    #if !os(Windows)
    /// Whether the models run on the graphics processor here: tried in a process of its own, which a driver may crash or
    /// hang without harm to this one (NVIDIA's and Mesa's together are known to). Its verdict comes back as its line
    static func graphicsWorks(executable: String) -> ProbeResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable).resolvingSymlinksInPath()
        process.arguments = ["--probe"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        guard (try? process.run()) != nil else {
            return ProbeResult()
        }
        guard ended.wait(timeout: .now() + (Self.anyGraphics ? 900 : 30)) == .success else {
            // SIGKILL: the child keeps the signal mask of the thread that started it, where SIGTERM may be blocked
            kill(process.processIdentifier, SIGKILL)
            return ProbeResult(verdict: .timedOut)
        }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let line = text.split(separator: "\n").last { $0.hasPrefix("ogura-probe ") }.map(String.init) ?? ""
        let result = ProbeResult(line: line)
        // A verdict of use only from a process that ended well
        guard process.terminationReason == .exit, process.terminationStatus == 0 || result.verdict != .usable else {
            return ProbeResult(verdict: .failed, graphicsMilliseconds: result.graphicsMilliseconds, processorMilliseconds: result.processorMilliseconds)
        }
        return result
    }
    #endif

    /// How many times faster than the processor the GPU must compute genmai's long sentence to be used: a GPU that is
    /// barely faster (an integrated one) takes memory and power for little
    static let fasterBy = 1.5

    /// The verdict on a GPU that has computed the check (`right` when its values are), from the long sentence's times:
    /// usable when it is `fasterBy` times as fast as the processor or more (`anySpeed`: however slow, for tests)
    static func verdict(right: Bool, graphicsMilliseconds: Int, processorMilliseconds: Int, anySpeed: Bool) -> ProbeVerdict {
        guard right else {
            return .wrongValues
        }
        guard anySpeed || (graphicsMilliseconds >= 0 && Double(graphicsMilliseconds) * Self.fasterBy <= Double(processorMilliseconds)) else {
            return .slower
        }
        return .usable
    }

    #if os(Windows)
    /// On Windows the GPU is not tried (see `prepare`): nothing is loaded, and the line says the check failed
    public static func probe() -> Bool {
        FileHandle.standardOutput.write(Data((ProbeResult().line + "\n").utf8))
        return false
    }
    #else
    /// In the process of its own (`--probe`): gives up the network, loads the libraries with the GPU's, and takes the
    /// GPU when it is a real one (a processor made to look like one, llvmpipe, would be slower than the processor itself),
    /// computes genmai's check right (see `GraphicsCheck`), and computes it faster than the processor by `fasterBy`. Writes
    /// its verdict as one line (see `ProbeResult`)
    public static func probe() -> Bool {
        var result = ProbeResult()
        defer {
            FileHandle.standardOutput.write(Data((result.line + "\n").utf8))
        }
        guard ogura_forbid_network() else {
            return false
        }
        ogura_silence_llama()
        let devices = Self.load(graphics: true)
        let real = devices.count > 1 && !devices.contains { name in
            ["llvmpipe", "lavapipe", "SwiftShader", "softpipe"].contains { name.localizedCaseInsensitiveContains($0) }
        }
        result.verdict = .noRealGPU
        guard real || (Self.anyGraphics && devices.count > 1) else {
            return false
        }
        let checked = Self.checkScores(resources: AppContainer.resourcesDirectoryURL())
        result.graphicsMilliseconds = checked.graphicsMilliseconds
        result.processorMilliseconds = checked.processorMilliseconds
        let wrong = checked.failure ?? GraphicsCheck.verdict(processor: checked.processor, graphics: checked.graphics)
        // What was compared, for a person reading the probe's output (the server reads the verdict's line only)
        let scores = { (values: [Float]) in values.map { String(format: "%.3f", $0) }.joined(separator: " ") }
        FileHandle.standardOutput.write(Data("ogura-probe-scores processor \(scores(checked.processor)) graphics \(scores(checked.graphics))\(wrong.map { ": " + $0 } ?? "")\n".utf8))
        let right = wrong == nil
        result.verdict = Self.verdict(right: right, graphicsMilliseconds: checked.graphicsMilliseconds,
                                      processorMilliseconds: checked.processorMilliseconds, anySpeed: Self.anyGraphics)
        return result.verdict == .usable
    }

    /// The check's log-probabilities on each device (right, wrong, … in the order of `GraphicsCheck.sentences`), why the
    /// GPU's could not be had, and the time of the long sentence on each device: computed again whole (another character
    /// before it, so that nothing of the last evaluation serves it) after a first run of each. Loads genmai twice: on the
    /// processor, then with every layer on the GPU
    static func checkScores(resources: URL) -> (processor: [Float], graphics: [Float], failure: String?, graphicsMilliseconds: Int, processorMilliseconds: Int) {
        let genmai = resources.appendingPathComponent("genmai/ggml-model-Q5_K_M.gguf", isDirectory: false)
        guard FileManager.default.fileExists(atPath: genmai.path) else {
            return ([], [], "no genmai", -1, -1)
        }
        func scores(_ converter: KanaKanjiConverter) -> [Float] {
            GraphicsCheck.sentences.flatMap { sentence in
                [sentence.right, sentence.wrong].map { converter.zenzaiInputLogProbability($0, modelURL: genmai) ?? .nan }
            }
        }
        // The second of two runs (the first may still make the GPU's pipelines of its shapes)
        func timed(_ converter: KanaKanjiConverter) -> Int {
            let long = GraphicsCheck.sentences[GraphicsCheck.sentences.count - 1]
            var milliseconds = -1
            for first in ["ア", "イ"] {
                let started = Date()
                _ = converter.zenzaiInputLogProbability(first + long.right, modelURL: genmai)
                milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            }
            return milliseconds
        }
        ZenzaiGraphics.everyLayer = false
        let processorConverter = KanaKanjiConverter.withDefaultDictionary()
        let processor = scores(processorConverter)
        let processorMilliseconds = timed(processorConverter)
        ZenzaiGraphics.everyLayer = true
        let graphicsConverter = KanaKanjiConverter.withDefaultDictionary()
        let graphics = scores(graphicsConverter)
        let failure = ZenzaiGraphics.failure
        let graphicsMilliseconds = timed(graphicsConverter)
        return (processor, graphics, failure, graphicsMilliseconds, processorMilliseconds)
    }
    #endif
}

/// The probe's check of the GPU: genmai's log-probabilities of a right and a wrong writing of fixed sentences, on the GPU
/// against the processor in the same process
enum GraphicsCheck {
    struct Sentence {
        var right: String
        var wrong: String
    }

    /// Short ones, and a long one (over 100 tokens: the batches of 32 rows and more, and the values of genmai's second layer
    /// that pass half precision's range). Each wrong writing is far behind the right one (the long one has the wrong words of
    /// the short ones in it): the GPU's rounding must not be able to turn the choice
    static let sentences: [Sentence] = [
        Sentence(right: "今日は天気がいいので、駅まで歩いて行きます。", wrong: "今日は転機がいいので、駅まで歩いて行きます。"),
        Sentence(right: "来週の会議の資料を、金曜日までに送ってください。", wrong: "来週の会議の史料を、金曜日までに送ってください。"),
        Sentence(right: "今日は天気がいいので、駅まで歩いて行きます。来週の会議の資料を、金曜日までに送ってください。この本は昔の日本の生活を詳しく書いています。",
                 wrong: "今日は転機がいいので、駅まで歩いて行きます。来週の会議の史料を、金曜日までに送ってください。この本は昔の日本の生活を詳しく描いています。"),
    ]

    /// How far the GPU's log-probability of a writing may be from the processor's: `absolute` nats and `relative` of it
    static let absolute: Float = 1.5
    static let relative: Float = 0.05

    /// Nil when the GPU's scores are finite, within the margin of the processor's, and prefer the same writing; else why not.
    /// `processor` and `graphics` hold right, wrong, right, wrong, … in the order of `sentences`
    static func verdict(processor: [Float], graphics: [Float]) -> String? {
        guard processor.count == graphics.count, processor.count == 2 * Self.sentences.count else {
            return "the check scored \(graphics.count) writings of \(2 * Self.sentences.count)"
        }
        guard processor.allSatisfy(\.isFinite) else {
            return "the processor's scores are not all finite"
        }
        guard graphics.allSatisfy(\.isFinite) else {
            return "the GPU's scores are not all finite"
        }
        for (index, (p, g)) in zip(processor, graphics).enumerated() where abs(p - g) > Self.absolute + Self.relative * abs(p) {
            return "the GPU's score \(index) is \(g), the processor's \(p)"
        }
        for index in stride(from: 0, to: processor.count, by: 2) where (processor[index] > processor[index + 1]) != (graphics[index] > graphics[index + 1]) {
            return "the GPU prefers another writing of sentence \(index / 2)"
        }
        return nil
    }
}
