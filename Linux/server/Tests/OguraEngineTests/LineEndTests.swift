@testable import Core
import Foundation
@testable import OguraEngine
import Testing

@Suite("アプリが伝える前後の文の改行", .serialized)
@MainActor
struct LineEndTests {
    @Test("\\r\\n も \\r だけの改行も \\n になり、ほかは変わらない")
    func lineEndsAreUnified() {
        #expect(Input.unifyingLineEnds("一行目\r\n二行目") == "一行目\n二行目")
        #expect(Input.unifyingLineEnds("一行目\r二行目\n三行目") == "一行目\n二行目\n三行目")
        #expect(Input.unifyingLineEnds("\r\n\r\n") == "\n\n")
        #expect(Input.unifyingLineEnds("\r\r\n") == "\n\n")
        #expect(Input.unifyingLineEnds("\n\r") == "\n\n")
        #expect(Input.unifyingLineEnds("改行のない文") == "改行のない文")
        #expect(Input.unifyingLineEnds("") == "")
        let unified = Input.unifyingLineEnds(Surrounding(left: "前の行\r\n", right: "\r\n後ろの行"))
        #expect(unified == Surrounding(left: "前の行\n", right: "\n後ろの行"))
    }

    #if os(Windows)
    @Test("Windows では、打ち始めにアプリが伝えた前後の文の改行が \\n になって Core に渡る")
    func surroundingLineEndsOnWindows() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-input-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options = Engine.Options(resources: folder, memory: folder.appendingPathComponent("memory", isDirectory: true))
        options.usesZenzai = false
        options.convertsInBackground = false
        let input = Input(engine: Engine(options: options))
        _ = input.handle(LinuxKey(symbol: UInt32(UInt8(ascii: "k"))), surrounding: Surrounding(left: "前の行\r\n今の行。", right: "後ろ\r\n次の行"))
        #expect(input.leftSideContext(maxCount: 30) == "前の行\n今の行。")
        #expect(input.rightSideContext(maxCount: 30) == "後ろ\n次の行")
    }
    #endif
}
