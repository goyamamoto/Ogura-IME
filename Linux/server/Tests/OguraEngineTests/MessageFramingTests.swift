import Foundation
@testable import OguraEngine
import Testing

@Suite("メッセージの区切り")
struct MessageFramingTests {
    @Test("続けて届いたものも、途中で切れて届いたものも、1 通ずつ取り出せる")
    func framesAreTakenApart() throws {
        let messages = [Data("{\"id\":1}".utf8), Data(), Data(String(repeating: "あ", count: 1000).utf8)]
        let bytes = messages.flatMap(MessageReader.frame)
        for size in [1, 3, 7, 4096] {
            var reader = MessageReader()
            var taken: [Data] = []
            for start in stride(from: 0, to: bytes.count, by: size) {
                reader.append(bytes[start ..< min(start + size, bytes.count)])
                while let message = try reader.next() {
                    taken.append(message)
                }
            }
            #expect(taken == messages)
        }
    }

    @Test("長すぎる 1 通は、読まずに断る")
    func longMessageIsRefused() {
        var reader = MessageReader()
        reader.append([0xFF, 0xFF, 0xFF, 0x7F])
        #expect(throws: MessageReader.Failure.self) {
            try reader.next()
        }
    }
}
