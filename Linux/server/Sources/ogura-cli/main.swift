import Core
import Foundation
import OguraEngine

// Types keys into the engine as a user does, for checking a build and for measuring. What is typed is romaji, with
// {Enter}, {Space}, {Left}, {Shift+Left}, {F7}, {Pause} (a pause of 0.4 seconds) and the like between braces.
//
//   ogura-cli type <keys>...              the text committed for each (Enter is pressed at the end), and what was shown
//   ogura-cli sentences <file.tsv> <out>  the Latin evaluation's format (kind, keys, expected): one JSON line each
//   ogura-cli times <keys>                how long each key takes
//   ogura-cli devices                     what the models run on
//
// Options: --cpu (the processor, the default), --gpu (the GPU as the server's --gpu takes it), --zenz (the small model), --plain (no language model), --wait (each key waits for its conversion), --memory <dir> (the learning data; a new folder
// by default, so that nothing is learned)

let symbols: [String: UInt32] = [
    "Enter": 0xFF0D, "Space": 0x20, "Tab": 0xFF09, "Escape": 0xFF1B, "BackSpace": 0xFF08, "Delete": 0xFFFF,
    "Left": 0xFF51, "Up": 0xFF52, "Right": 0xFF53, "Down": 0xFF54, "Home": 0xFF50, "End": 0xFF57,
    "F6": 0xFFC3, "F7": 0xFFC4, "F8": 0xFFC5, "F9": 0xFFC6, "F10": 0xFFC7,
    "Henkan": 0xFF23, "Muhenkan": 0xFF22, "Eisu": 0xFF30, "Kana": 0xFF27, "Lang1": 0xFF31, "Lang2": 0xFF34,
    "Zenkaku_Hankaku": 0xFF2A, "Katakana": 0xFF26
]

enum Stroke {
    case key(LinuxKey)
    case pause
}

func strokes(_ text: String) -> [Stroke] {
    var result: [Stroke] = []
    var rest = Substring(text)
    while let character = rest.popFirst() {
        guard character == "{", let end = rest.firstIndex(of: "}") else {
            guard let scalar = character.unicodeScalars.first else { continue }
            let shift = character.isUppercase ? LinuxKey.Modifier.shift : 0
            result.append(.key(LinuxKey(symbol: scalar.value < 0x100 ? scalar.value : 0x0100_0000 + scalar.value, modifiers: shift)))
            continue
        }
        var name = String(rest[..<end])
        rest = rest[rest.index(after: end)...]
        if name == "Pause" {
            result.append(.pause)
            continue
        }
        var modifiers: UInt32 = 0
        while let plus = name.firstIndex(of: "+"), name.count > 1 {
            switch name[..<plus] {
            case "Shift": modifiers |= LinuxKey.Modifier.shift
            case "Ctrl": modifiers |= LinuxKey.Modifier.control
            case "Alt": modifiers |= LinuxKey.Modifier.alt
            default: break
            }
            name = String(name[name.index(after: plus)...])
        }
        if let symbol = symbols[name] ?? (name.count == 1 ? name.unicodeScalars.first?.value : nil) {
            result.append(.key(LinuxKey(symbol: symbol, modifiers: modifiers)))
        }
    }
    return result
}

@MainActor
final class Typist {
    let input: Input
    var committed = ""
    var shown: [String] = []
    var latest: View

    init(engine: Engine) {
        self.input = engine.makeInput()
        self.latest = self.input.view()
        self.input.onUpdate = { [weak self] reply in
            self?.take(reply)
        }
    }

    func take(_ reply: Reply) {
        self.committed += (reply.commits ?? []).joined()
        if let view = reply.view {
            self.latest = view
        }
        let text = self.committed + self.latest.preedit.map(\.text).joined()
        if self.shown.last != text {
            self.shown.append(text)
        }
    }

    func press(_ key: LinuxKey) {
        let reply = self.input.handle(key, surrounding: Surrounding(left: String(self.committed.suffix(60)), right: ""))
        self.take(reply)
        if reply.handled == false, let character = key.symbol < 0x100 ? Unicode.Scalar(key.symbol) : nil, key.modifiers & ~LinuxKey.Modifier.shift == 0 {
            self.committed.unicodeScalars.append(character)
        }
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func flag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}
@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index ... index + 1)
    return value
}
let cpu = flag("--cpu"), waits = flag("--wait")
let memory = option("--memory").map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? FileManager.default.temporaryDirectory.appendingPathComponent("ogura-cli-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

let gpu = flag("--gpu"), zenz = flag("--zenz"), plain = flag("--plain")
if arguments.first == "--probe" {
    exit(Startup.probe() ? 0 : 1)
}
guard let devices = Startup.prepare(gpu && !cpu ? .automatic : .processor) else {
    print("the system did not let the network be given up")
    exit(1)
}
if let note = Startup.graphicsNote {
    FileHandle.standardError.write(Data("ogura-cli: \(note)\n".utf8))
}

@MainActor func run() async {
    var options = Engine.Options(memory: memory)
    options.convertsInBackground = !waits
    options.usesZenzai = !devices.isEmpty && !plain
    let engine = Engine(options: options, judgeInBackground: false)
    if zenz {
        var settings = Settings()
        settings.model = .zenz
        settings.apply()
    }
    switch arguments.first {
    case "devices":
        print(devices.isEmpty ? "none" : devices.joined(separator: "\n"))
        if let note = Startup.graphicsNote {
            print(note)
        }
    case "type":
        for keys in arguments.dropFirst() {
            let typist = Typist(engine: engine)
            await type(strokes(keys), into: typist)
            typist.press(LinuxKey(symbol: 0xFF0D))
            print("\(keys)\t\(typist.committed)")
        }
    case "times":
        let typist = Typist(engine: engine)
        var last = ContinuousClock.now
        for stroke in strokes(arguments.dropFirst().joined()) {
            guard case .key(let key) = stroke else { continue }
            last = .now
            typist.press(key)
            let taken = ContinuousClock.now - last
            print("\(String(UnicodeScalar(key.symbol < 0x100 ? UInt8(key.symbol) : 0x2E)))\t\(taken)")
        }
        last = .now
        typist.press(LinuxKey(symbol: 0xFF0D))
        print("Enter\t\(ContinuousClock.now - last)\t\(typist.committed)")
    case "sentences":
        guard arguments.count == 3, let text = try? String(contentsOfFile: arguments[1], encoding: .utf8) else {
            print("sentences <file.tsv> <out.jsonl>")
            return
        }
        var lines: [String] = []
        for row in text.split(separator: "\n") where !row.hasPrefix("#") {
            let fields = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3 else { continue }
            let typist = Typist(engine: engine)
            await type(fields[1].map { .key(LinuxKey(symbol: $0.unicodeScalars.first!.value, modifiers: $0.isUppercase ? 1 : 0)) }, into: typist)
            try? await Task.sleep(for: .milliseconds(400))
            await settle()
            let paused = typist.committed + typist.latest.preedit.map(\.text).joined()
            typist.press(LinuxKey(symbol: 0xFF0D))
            let record: [String: Any] = ["kind": fields[0], "keys": fields[1], "expected": fields[2], "paused": paused, "committed": typist.committed, "shown": typist.shown]
            if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]) {
                lines.append(String(decoding: data, as: UTF8.self))
            }
        }
        try? (lines.joined(separator: "\n") + "\n").write(toFile: arguments[2], atomically: true, encoding: .utf8)
        print("\(lines.count) sentences")
    default:
        print("usage: ogura-cli [--cpu] [--wait] [--memory <dir>] devices | type <keys>... | times <keys> | sentences <file.tsv> <out.jsonl>")
    }
}

@MainActor func type(_ strokes: [Stroke], into typist: Typist) async {
    for stroke in strokes {
        switch stroke {
        case .key(let key):
            typist.press(key)
            // As a fast typist: the conversions in the background get their turn between keys
            await Task.yield()
        case .pause:
            try? await Task.sleep(for: .milliseconds(400))
            await settle()
        }
    }
}

/// Lets the conversions under way come
@MainActor func settle() async {
    for _ in 0 ..< 3 {
        await withCheckedContinuation { continuation in
            BackgroundConversionScheduler.shared.schedule({}, then: { continuation.resume() })
        }
        await Task.yield()
    }
}

Task { @MainActor in
    await run()
    exit(0)
}
dispatchMain()
