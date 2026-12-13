import Foundation
#if os(Linux)
import Glibc
#endif
import KanaKanjiConverterModuleWithDefaultDictionary
import LinuxSupport
@testable import OguraEngine
import Testing

/// The typing's language models on the GPU (`--gpu`: `Startup.prepare(.automatic)`, `Startup.probe`). The tests of the
/// start need `OGURA_TEST_SERVER` (the ogura-server binary, for its `--probe`), `OGURA_BACKENDS` (llama.cpp's backends)
/// and `OGURA_RESOURCES` (the models), and the refusal `OGURA_TEST_NO_GPU=1` (a machine without a real GPU: the VM, with
/// Mesa's software Vulkan or none); each runs in a process of its own, as ggml's registry and the environment are the
/// process's
@Suite("打鍵の言語モデルを GPU で")
struct GraphicsTests {
    static let environment = ProcessInfo.processInfo.environment
    static let canStart = ["OGURA_TEST_SERVER", "OGURA_BACKENDS", "OGURA_RESOURCES"].allSatisfy { environment[$0] != nil }

    @Test("GPU の確かめは、どれも有限で、CPU との差がしきい値の中で、同じ書き方を選ぶときだけ通る")
    func verdict() {
        let processor: [Float] = [-10, -20, -12, -18, -60, -66]
        #expect(GraphicsCheck.verdict(processor: processor, graphics: processor) == nil)
        #expect(GraphicsCheck.verdict(processor: processor, graphics: processor.map { $0 + 1.4 }) == nil)
        // Past the margin: 1.5 nats and 5 % (−60: 4.5)
        #expect(GraphicsCheck.verdict(processor: processor, graphics: [-10, -20, -12, -18, -65, -66]) != nil)
        #expect(GraphicsCheck.verdict(processor: processor, graphics: [-13, -20, -12, -18, -60, -66]) != nil)
        // Not finite
        #expect(GraphicsCheck.verdict(processor: processor, graphics: [.nan, -20, -12, -18, -60, -66]) != nil)
        #expect(GraphicsCheck.verdict(processor: processor, graphics: [-10, -.infinity, -12, -18, -60, -66]) != nil)
        // Another writing preferred, within the margin
        #expect(GraphicsCheck.verdict(processor: [-10, -10.5, -12, -18, -60, -66], graphics: [-10.5, -10, -12, -18, -60, -66]) != nil)
        // Too few
        #expect(GraphicsCheck.verdict(processor: processor, graphics: Array(processor.prefix(4))) != nil)
    }

    @Test("GPU の確かめの答え: 値が違えば wrong-values、CPU の 1.5 倍より速くなければ slower、そうでなければ usable")
    func probeVerdicts() {
        #expect(Startup.verdict(right: false, graphicsMilliseconds: 10, processorMilliseconds: 200, anySpeed: false) == .wrongValues)
        #expect(Startup.verdict(right: true, graphicsMilliseconds: 31, processorMilliseconds: 203, anySpeed: false) == .usable)
        #expect(Startup.verdict(right: true, graphicsMilliseconds: 100, processorMilliseconds: 150, anySpeed: false) == .usable)
        #expect(Startup.verdict(right: true, graphicsMilliseconds: 101, processorMilliseconds: 150, anySpeed: false) == .slower)
        #expect(Startup.verdict(right: true, graphicsMilliseconds: -1, processorMilliseconds: 200, anySpeed: false) == .slower)
        #expect(Startup.verdict(right: true, graphicsMilliseconds: 300, processorMilliseconds: 200, anySpeed: true) == .usable)
    }

    @Test("GPU の確かめの行は、書いたとおりに読み戻せ、読めない行は failed")
    func probeLines() {
        for verdict in [Startup.ProbeVerdict.usable, .noRealGPU, .wrongValues, .slower, .timedOut, .failed] {
            let result = Startup.ProbeResult(verdict: verdict, graphicsMilliseconds: 31, processorMilliseconds: 203)
            #expect(Startup.ProbeResult(line: result.line) == result)
        }
        for line in ["", "ogura-probe", "ogura-probe usable 1", "ogura-probe fast 1 2", "probe usable 1 2", "ogura-probe usable x 2"] {
            #expect(Startup.ProbeResult(line: line).verdict == .failed)
        }
    }

    #if os(Windows)
    @Test("Windows では --gpu を受けても GPU を確かめも登録もせず、CPU だけで打鍵を変換し、そう言う 1 行を残す")
    func windowsTakesNoGraphics() {
        let processor = Startup.prepare(.processor, forbidNetwork: false) ?? []
        let devices = Startup.prepare(.automatic, forbidNetwork: false) ?? []
        #expect(devices == processor)
        #expect(Startup.graphicsNote == "typing on the processor: the GPU is not tried on Windows")
        #expect(!Startup.computesOnGraphics)
        // The probe loads nothing and finds no GPU to use
        #expect(!Startup.probe())
    }
    #else
    @Test("既定（--gpu なし）では確かめもせず、GPU を登録せず、言語モデルは今までどおり", .enabled(if: Self.canStart))
    func processorByDefault() async {
        await #expect(processExitsWith: .success) {
            let server = ProcessInfo.processInfo.environment["OGURA_TEST_SERVER"]!
            let devices = Startup.prepare(.processor, forbidNetwork: false, executable: server) ?? []
            exit(devices.count == 1 && Startup.graphicsNote == nil && !Startup.computesOnGraphics && !ZenzaiGraphics.everyLayer ? 0 : 2)
        }
    }

    @Test("--gpu でも、本物の GPU がなければ（ソフトウェアの Vulkan だけなら）確かめで断り、CPU だけで打鍵を変換する",
          .enabled(if: Self.canStart && Self.environment["OGURA_TEST_NO_GPU"] == "1"))
    func refusedWithoutARealGPU() async {
        await #expect(processExitsWith: .success) {
            unsetenv("OGURA_GPU_CHECK")
            let server = ProcessInfo.processInfo.environment["OGURA_TEST_SERVER"]!
            let devices = Startup.prepare(.automatic, forbidNetwork: false, executable: server) ?? []
            let note = Startup.graphicsNote ?? ""
            FileHandle.standardError.write(Data("\(devices) \(note)\n".utf8))
            exit(devices.count == 1 && !Startup.computesOnGraphics && !ZenzaiGraphics.everyLayer
                 && note.hasPrefix("typing on the processor: the GPU check ") ? 0 : 2)
        }
    }
    #endif
}
