import Foundation

/// Takes messages apart from the bytes of a connection: each is four bytes of length (little endian) and so many bytes of
/// JSON
struct MessageReader {
    enum Failure: Error {
        case tooLong
    }

    private var buffer: [UInt8] = []

    mutating func append(_ bytes: some Sequence<UInt8>) {
        self.buffer.append(contentsOf: bytes)
    }

    /// The next whole message. Nil when more bytes are needed
    mutating func next() throws -> Data? {
        guard self.buffer.count >= 4 else {
            return nil
        }
        let length = self.buffer.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard length <= Protocol.longestMessage else {
            throw Failure.tooLong
        }
        guard self.buffer.count >= 4 + length else {
            return nil
        }
        let message = Data(self.buffer[4 ..< 4 + length])
        self.buffer.removeFirst(4 + length)
        return message
    }

    static func frame(_ message: Data) -> [UInt8] {
        (0 ..< 4).map { UInt8(truncatingIfNeeded: message.count >> (8 * $0)) } + message
    }
}
