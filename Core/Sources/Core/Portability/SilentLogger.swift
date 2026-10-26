#if !canImport(OSLog)
/// `Logger` and its messages where the system has no unified log: nothing is kept. What is typed must not end up in a
/// file, and the messages Core logs are for development only
struct Logger: Sendable {
    init(subsystem: String, category: String) {}

    func debug(_ message: SilentLogMessage) {}
    func notice(_ message: SilentLogMessage) {}
}

struct SilentLogMessage: ExpressibleByStringInterpolation {
    enum Privacy {
        case `public`
        case `private`
    }

    struct StringInterpolation: StringInterpolationProtocol {
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ literal: String) {}
        mutating func appendInterpolation<Value>(_ value: Value, privacy: Privacy = .private) {}
    }

    init(stringLiteral value: String) {}
    init(stringInterpolation: StringInterpolation) {}
}
#endif
