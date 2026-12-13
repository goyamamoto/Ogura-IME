/// What a front end (the fcitx5 addon) and the server say to each other, as JSON values each after its length in four
/// bytes (little endian). A front end numbers its requests; the server answers each with the same number, in order, and
/// in between sends updates of its own (the conversion made in the background). What an input shows travels whole each
/// time, so the last one received is what to show.
public enum Protocol {
    /// Changes when a front end of another version could not understand the server
    public static let version = 1
    /// No message is longer: a longer one ends the connection
    public static let longestMessage = 1 << 20
}

public struct Request: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// First on a connection: `version`
        case hello
        /// A key pressed in the input `context`: `key`, with `surrounding` when the app tells it
        case key
        /// The input got the focus
        case focusIn
        /// The input lost the focus: what it shows is committed
        case focusOut
        /// The app took the text being typed away (moved the cursor by mouse, say): commits what it shows
        case commit
        /// A candidate picked with the mouse: `row`
        case pick
        /// Japanese or Latin input: `mode`
        case mode
        /// The input is gone
        case close
        /// The user's settings, after hello and whenever they change: `settings`
        case settings
    }

    public var id: Int
    public var kind: Kind
    public var context: String?
    public var version: Int?
    public var key: LinuxKey?
    public var surrounding: Surrounding?
    public var row: Int?
    public var mode: Mode?
    public var settings: Settings?

    public init(id: Int, kind: Kind, context: String? = nil, version: Int? = nil, key: LinuxKey? = nil, surrounding: Surrounding? = nil, row: Int? = nil, mode: Mode? = nil, settings: Settings? = nil) {
        self.id = id
        self.kind = kind
        self.context = context
        self.version = version
        self.key = key
        self.surrounding = surrounding
        self.row = row
        self.mode = mode
        self.settings = settings
    }
}

/// The settings the front end keeps and its user changes. What is missing stays as it is
public struct Settings: Codable, Sendable, Equatable {
    public enum Keys: String, Codable, Sendable {
        case msIME
        case macOS
    }

    public enum Punctuation: String, Codable, Sendable {
        /// 、。
        case japanese
        /// ，。
        case commaKuten
        /// 、．
        case toutenPeriod
        /// ，．
        case western
    }

    public enum Learning: String, Codable, Sendable {
        case inputAndOutput
        case onlyOutput
        case nothing
    }

    public enum Model: String, Codable, Sendable {
        case genmai
        case zenz
    }

    /// What the 変換 and 無変換 keys do
    public enum HenkanKeys: String, Codable, Sendable {
        /// 変換 converts (as Space), 無変換 turns what is typed into katakana: the default
        case convert
        /// 変換 is the かな key (Lang1: hiragana) and 無変換 the 英数 key (Lang2: Latin letters), in every state, as
        /// MS-IME can set them (IME-オン, IME-オフ) for keyboards whose thumb keys are 変換 and 無変換
        case switchMode
    }

    public var liveConversion: Bool?
    public var keys: Keys?
    public var halfWidthSpace: Bool?
    public var halfWidthSymbols: Bool?
    public var punctuation: Punctuation?
    public var learning: Learning?
    public var model: Model?
    /// Absent: `convert`
    public var henkanKeys: HenkanKeys?

    public init() {}
}

/// The text around the cursor, no more than the conversion reads
public struct Surrounding: Codable, Sendable, Equatable {
    public var left: String
    public var right: String

    public init(left: String, right: String) {
        self.left = left
        self.right = right
    }
}

public enum Mode: String, Codable, Sendable {
    case japanese
    case latin
}

public struct Reply: Codable, Sendable, Equatable {
    /// The request answered. Nil in an update the server sends of its own
    public var id: Int?
    public var context: String?
    /// Whether the key was the input method's. When not, the app gets it (after `commits`)
    public var handled: Bool?
    /// Text to put in the app, in order, before showing `view`
    public var commits: [String]?
    /// What to show now
    public var view: View?
    /// Why the request could not be answered
    public var error: String?

    public init(id: Int? = nil, context: String? = nil, handled: Bool? = nil, commits: [String]? = nil, view: View? = nil, error: String? = nil) {
        self.id = id
        self.context = context
        self.handled = handled
        self.commits = commits
        self.view = view
        self.error = error
    }
}

/// What an input shows
public struct View: Codable, Sendable, Equatable {
    public struct Part: Codable, Sendable, Equatable {
        public enum Style: String, Codable, Sendable {
            case plain
            /// The clause being converted
            case focused
            /// The other clauses
            case unfocused
        }

        public var text: String
        public var style: Style
    }

    public struct Candidate: Codable, Sendable, Equatable {
        public var text: String
        public var note: String?
    }

    /// The text being typed, not yet in the app
    public var preedit: [Part]
    /// The cursor in it, counted in Unicode scalars
    public var cursor: Int
    public var candidates: [Candidate]
    /// The candidate chosen, when one is
    public var selected: Int?
    /// Whether the candidates are numbered (number keys pick them)
    public var numbered: Bool
    /// How many candidates a page has
    public var pageSize: Int
    public var mode: Mode
}
