#if os(Linux) || os(Windows)
import Foundation

/// The settings as one JSON object in a file the user can read and edit, keyed as `UserDefaults` is on the Mac. A value
/// encoded as JSON data (`Config.Learning` and the like) is kept as that JSON, not as data. Read once; every change is
/// written at once, to a file only the user can read
public final class SettingsFile: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var values: [String: JSONValue]
    /// Whether changes are written to the file. Off where another program keeps the settings
    public var keepsChanges: Bool {
        get { self.lock.withLock { self.isKeepingChanges } }
        set { self.lock.withLock { self.isKeepingChanges = newValue } }
    }
    private var isKeepingChanges = true

    public init(url: URL) {
        self.url = url
        self.values = Self.read(url)
    }

    func object(forKey key: String) -> Any? {
        self.lock.withLock {
            switch self.values[key] {
            case .bool(let value): value
            case .int(let value): value
            case .double(let value): value
            case .string(let value): value
            case .array, .object, .null, nil: nil
            }
        }
    }

    func string(forKey key: String) -> String? {
        self.lock.withLock {
            if case .string(let value) = self.values[key] {
                value
            } else {
                nil
            }
        }
    }

    func data(forKey key: String) -> Data? {
        self.lock.withLock {
            self.values[key].flatMap { try? JSONEncoder().encode($0) }
        }
    }

    func set(_ value: Any?, forKey key: String) {
        self.lock.withLock {
            self.values[key] = JSONValue(value)
            if self.isKeepingChanges {
                self.write()
            }
        }
    }

    private static func read(_ url: URL) -> [String: JSONValue] {
        guard let data = try? Data(contentsOf: url) else {
            return [:]
        }
        return (try? JSONDecoder().decode([String: JSONValue].self, from: data)) ?? [:]
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self.values) else {
            return
        }
        let directory = self.url.deletingLastPathComponent()
        #if os(Windows)
        // No mode bits on Windows: the file has the access of its folder in the user's profile
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: self.url, options: .atomic)
        #else
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: self.url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.url.path)
        #endif
    }
}

/// One JSON value
enum JSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// A setting's value as the settings give it: a flag, a number, a text, or JSON data. Nil (the setting is removed) for
    /// nothing
    init?(_ value: Any?) {
        switch value {
        case let value as Bool: self = .bool(value)
        case let value as Int: self = .int(value)
        case let value as Double: self = .double(value)
        case let value as String: self = .string(value)
        case let value as Data:
            guard let decoded = try? JSONDecoder().decode(JSONValue.self, from: value) else {
                return nil
            }
            self = decoded
        default: return nil
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
#endif
