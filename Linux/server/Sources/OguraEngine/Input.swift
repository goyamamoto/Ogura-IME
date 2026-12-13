import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// One input of an app (a text field): a session of Core and what it shows. The front end sends it keys and shows its
/// view; it makes no decisions about the input itself
@MainActor
public final class Input: InputSessionHost {
    private let engine: Engine
    public let session: InputSession
    /// The text around what is being typed: what the app told with the key that began it, and what went into the app
    /// from it since. What the app tells while it is typed is not read: some apps tell the text with what is typed in it
    /// (LibreOffice does), and the conversion would take its own unconverted kana for the text before it, and go on in kana
    private var surrounding: Surrounding?
    private var commits: [String] = []
    private var isHandling = false
    private var mode: Mode = .japanese
    /// How far 無変換 has gone through the kinds of kana, until another key
    private var muhenkanStep = 0
    /// Told when what is shown changed though no key came (the conversion made in the background)
    public var onUpdate: (@MainActor (Reply) -> Void)?

    /// How many candidates a page has: as many as the number keys pick
    static let pageSize = 9

    init(engine: Engine) {
        self.engine = engine
        self.session = InputSession(
            segmentsManager: SegmentsManager(
                kanaKanjiConverter: engine.converter,
                applicationDirectoryURL: engine.options.memory,
                personalizationDirectoryURL: nil,
                context: SegmentsManager.Context(
                    useZenzai: engine.options.usesZenzai,
                    resourcesDirectoryURL: engine.options.resources,
                    readingJudge: engine.judge,
                    conversionScheduler: engine.options.convertsInBackground ? BackgroundConversionScheduler.shared : nil
                )
            )
        )
        self.session.host = self
        self.session.activate()
    }

    // MARK: - From the front end

    /// A key. `handled` false: the key is the app's, after the commits
    public func handle(_ key: LinuxKey, surrounding: Surrounding?) -> Reply {
        if self.session.inputState == .none {
            #if os(Windows)
            // Windows apps end their lines with \r\n (some with \r alone), Core splits the text on \n
            self.surrounding = surrounding.map(Self.unifyingLineEnds)
            #else
            self.surrounding = surrounding
            #endif
        }
        self.engine.postponeLearningDataCommit()
        if self.session.inputState == .none {
            self.engine.refreshDictionary()
        }
        let reply = self.replying {
            switch KeyTranslation.meaning(of: key, henkanKeys: self.engine.henkanKeys) {
            case .notForInput:
                return false
            case .henkan:
                self.muhenkanStep = 0
                return self.session.inputState == .none ? false : self.session.handle(Self.space(of: key))
            case .muhenkan:
                return self.muhenkan(key)
            case .modeToggle:
                // As MS-IME and Mozc have 半角/全角: the other of the two, by the keys that mean each (英数, かな). What is
                // being typed is committed first, as they do (英数 itself keeps it and goes on in Latin letters, as on the Mac)
                self.muhenkanStep = 0
                let keyCode: UInt16 = self.mode == .latin ? 104 : 102
                if self.session.inputState != .none {
                    self.session.commitComposition()
                }
                return self.session.handle(KeyEventCore(modifierFlags: [], characters: "", charactersIgnoringModifiers: "", keyCode: keyCode, timestamp: key.time, isRepeat: key.isRepeat))
            case .key(let event):
                self.muhenkanStep = 0
                return self.session.handle(event)
            }
        }
        if reply.commits != nil {
            self.engine.scheduleLearningDataCommit()
        }
        return reply
    }

    /// The text with every line ending as \n: \r\n, and \r alone, as \n
    static func unifyingLineEnds(_ surrounding: Surrounding) -> Surrounding {
        Surrounding(left: Self.unifyingLineEnds(surrounding.left), right: Self.unifyingLineEnds(surrounding.right))
    }

    static func unifyingLineEnds(_ text: String) -> String {
        // By scalars: \r\n is one Character in Swift
        var unified = String.UnicodeScalarView()
        var afterReturn = false
        for scalar in text.unicodeScalars {
            if scalar == "\r" {
                unified.append("\n")
            } else if scalar != "\n" || !afterReturn {
                unified.append(scalar)
            }
            afterReturn = scalar == "\r"
        }
        return String(unified)
    }

    /// Puts what is shown into the app
    public func commit() -> Reply {
        self.muhenkanStep = 0
        let reply = self.replying {
            self.session.commitComposition()
            return nil
        }
        self.engine.scheduleLearningDataCommit()
        return reply
    }

    /// The candidate in `row`, picked with the mouse
    public func pick(row: Int) -> Reply {
        let reply = self.replying {
            self.session.selectCandidateRow(row)
            self.session.submitCandidateFromWindow()
            return nil
        }
        self.engine.scheduleLearningDataCommit()
        return reply
    }

    public func setMode(_ mode: Mode) -> Reply {
        self.replying {
            self.mode = mode
            self.session.inputModeDidChange(to: mode == .latin ? .english : .japanese)
            return nil
        }
    }

    public func view() -> View {
        let marked = self.session.markedText
        var parts: [View.Part] = []
        var utf16Length = 0
        for element in marked where !element.content.isEmpty {
            let style: View.Part.Style = switch element.focus {
            case .focused: .focused
            case .unfocused: .unfocused
            case .none, .ghost: .plain
            }
            parts.append(View.Part(text: element.content, style: style))
            utf16Length += element.content.utf16.count
        }
        let text = parts.map(\.text).joined()
        // While a clause is converted the cursor is at its start: the desktop puts the candidates at the cursor, so they come
        // under the clause (Core's caret is at its end). No caret means the end
        let location = if let focused = parts.firstIndex(where: { $0.style == .focused }) {
            parts[..<focused].reduce(0) { $0 + $1.text.utf16.count }
        } else {
            marked.selectionRange.location == NSNotFound ? utf16Length : min(marked.selectionRange.location, utf16Length)
        }
        let cursor = text.unicodeScalars.distance(from: text.startIndex, to: String.Index(utf16Offset: location, in: text))
        let (candidates, selected, numbered): ([Candidate], Int?, Bool) = switch self.session.candidateWindow {
        case .hidden: ([], nil, false)
        case .composing(let candidates, let selection): (candidates, selection, false)
        case .selecting(let candidates, let selection): (candidates, selection, true)
        }
        return View(
            preedit: parts,
            cursor: cursor,
            candidates: self.session.segmentsManager.makeCandidatePresentations(candidates).map {
                View.Candidate(text: $0.candidate.text, note: $0.displayContext.annotationText)
            },
            selected: selected,
            numbered: numbered,
            pageSize: Self.pageSize,
            mode: self.mode
        )
    }

    private func replying(_ body: () -> Bool?) -> Reply {
        self.isHandling = true
        self.commits = []
        let handled = body()
        self.isHandling = false
        let commits = self.commits
        self.commits = []
        return Reply(handled: handled, commits: commits.isEmpty ? nil : commits, view: self.view())
    }

    private static func space(of key: LinuxKey) -> KeyEventCore {
        KeyEventCore(modifierFlags: [], characters: " ", charactersIgnoringModifiers: " ", keyCode: 49, timestamp: key.time, isRepeat: key.isRepeat)
    }

    /// 無変換: katakana, half-width katakana, hiragana, and over again, as MS-IME does
    private func muhenkan(_ key: LinuxKey) -> Bool {
        guard self.session.inputState != .none else {
            return false
        }
        let functions: [UInt16] = [98, 100, 97] // F7, F8, F6
        let keyCode = functions[self.muhenkanStep % functions.count]
        self.muhenkanStep += 1
        return self.session.handle(KeyEventCore(modifierFlags: [], characters: "", charactersIgnoringModifiers: "", keyCode: keyCode, timestamp: key.time, isRepeat: key.isRepeat))
    }

    // MARK: - InputSessionHost

    public func insertText(_ text: String) {
        self.commits.append(text)
        self.surrounding?.left += text
        if !self.isHandling {
            self.sendUpdate()
        }
    }

    public func updateMarkedText(_ markedText: SegmentsManager.MarkedText) {
        if !self.isHandling {
            self.sendUpdate()
        }
    }

    public func conversionDidUpdate() {
        if !self.isHandling {
            self.sendUpdate()
        }
    }

    public func switchInputMode(_ language: InputLanguage) {
        self.mode = language == .english ? .latin : .japanese
        if !self.isHandling {
            self.sendUpdate()
        }
    }

    public func candidateRow(forNumberKey number: Int) -> Int {
        guard case .selecting(_, let selection) = self.session.candidateWindow else {
            return number - 1
        }
        return (selection ?? 0) / Self.pageSize * Self.pageSize + number - 1
    }

    public func leftSideContext(maxCount: Int) -> String? {
        self.surrounding.map { String($0.left.suffix(maxCount)) }
    }

    public func rightSideContext(maxCount: Int) -> String? {
        self.surrounding.map { String($0.right.prefix(maxCount)) }
    }

    private func sendUpdate() {
        let commits = self.commits
        self.commits = []
        self.onUpdate?(Reply(commits: commits.isEmpty ? nil : commits, view: self.view()))
    }
}
