@testable import Core
import Foundation
import Glibc
import LinuxSupport
@testable import OguraEngine
import Testing

/// A front end: one connection, its requests answered one by one
private final class Client: @unchecked Sendable {
    private let descriptor: Int32
    private var reader = MessageReader()
    private var count = 0

    init?(path: String) {
        self.descriptor = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let descriptor = self.descriptor
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            return nil
        }
        var limit = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit {
        close(self.descriptor)
    }

    /// The answer, the updates before it left out. Nil when the server ended the connection
    func ask(_ kind: Request.Kind, context: String? = nil, _ fill: @Sendable (inout Request) -> Void = { _ in }) async -> Reply? {
        self.count += 1
        var request = Request(id: self.count, kind: kind, context: context)
        fill(&request)
        let sent = request
        // Waiting for the answer must not hold the main actor: the server answers on it
        return await Task.detached { self.exchange(sent) }.value
    }

    func key(_ character: Character, context: String) async -> Reply? {
        await self.ask(.key, context: context) { $0.key = LinuxKey(symbol: character.unicodeScalars.first!.value) }
    }

    private func exchange(_ request: Request) -> Reply? {
        guard let message = try? JSONEncoder().encode(request) else {
            return nil
        }
        return self.exchange(message, answerTo: request.id)
    }

    private func exchange(_ message: Data, answerTo id: Int) -> Reply? {
        let frame = MessageReader.frame(message)
        guard send(self.descriptor, frame, frame.count, Int32(MSG_NOSIGNAL)) == frame.count else {
            return nil
        }
        return self.receive { $0.id == id || $0.id == nil && $0.error != nil }
    }

    func sendRaw(_ bytes: [UInt8]) async -> Reply? {
        await Task.detached {
            _ = send(self.descriptor, bytes, bytes.count, Int32(MSG_NOSIGNAL))
            return self.receive { _ in true }
        }.value
    }

    private func receive(_ wanted: (Reply) -> Bool) -> Reply? {
        var bytes = [UInt8](repeating: 0, count: 65536)
        while true {
            while let message = try? self.reader.next() {
                if let reply = try? JSONDecoder().decode(Reply.self, from: message), wanted(reply) {
                    return reply
                }
            }
            let count = read(self.descriptor, &bytes, bytes.count)
            guard count > 0 else {
                return nil
            }
            self.reader.append(bytes.prefix(count))
        }
    }
}

/// A server in a folder of its own, which stays where it is. Without language models: they are not what is tested here
@MainActor
private struct Place {
    let path: String
    let server: Server

    init(idleTime: TimeInterval = Server.defaultIdleTime) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-server-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.path = folder.appendingPathComponent("run/engine.sock").path
        var options = Engine.Options(resources: folder, memory: folder.appendingPathComponent("memory", isDirectory: true))
        options.usesZenzai = false
        self.server = Server(engine: Engine(options: options), path: self.path, idleTime: idleTime)
        try self.server.start()
    }

    func client() throws -> Client {
        try #require(Client(path: self.path))
    }

    func greetedClient() async throws -> Client {
        let client = try self.client()
        let reply = await client.ask(.hello) { $0.version = Protocol.version }
        try #require(reply?.error == nil && reply != nil)
        return client
    }
}

/// How many times a server found no front end connected for its idle time
@MainActor
private final class Idleness {
    var count = 0

    func watch(_ server: Server) {
        server.onIdle = { [weak self] in
            self?.count += 1
        }
    }
}

// The settings are the process's: one test at a time
@Suite("サーバと入力方式のやり取り", .serialized)
@MainActor
struct ServerTests {
    @Test("ソケットもそのフォルダも、持ち主しか開けない")
    func socketIsPrivate() throws {
        let place = try Place()
        var information = stat()
        #expect(stat(place.path, &information) == 0)
        #expect(information.st_mode & 0o777 == 0o600)
        #expect(stat((place.path as NSString).deletingLastPathComponent, &information) == 0)
        #expect(information.st_mode & 0o777 == 0o700)
        place.server.stop()
    }

    @Test("つないだ相手のユーザーが分かる")
    func peerIsKnown() throws {
        var pair: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0, &pair) == 0)
        #expect(ogura_peer_user(pair[0]) == Int64(getuid()))
        pair.forEach { close($0) }
    }

    @Test("同じ場所に 2 つめのサーバは立たない")
    func onlyOneServer() throws {
        let place = try Place()
        let second = Server(engine: Engine(options: Engine.Options(resources: URL(fileURLWithPath: "/nonexistent"), memory: FileManager.default.temporaryDirectory.appendingPathComponent("ogura-\(UUID().uuidString)"))), path: place.path)
        #expect(throws: Server.Failure.self) {
            try second.start()
        }
        place.server.stop()
    }

    @Test("起動したあと入力方式がつながないまま時間がたつと、終わる合図を出す")
    func idleWhenNoFrontEndComes() async throws {
        let place = try Place(idleTime: 0.3)
        let idleness = Idleness()
        idleness.watch(place.server)
        try await Task.sleep(for: .milliseconds(700))
        #expect(idleness.count == 1)
        place.server.stop()
    }

    @Test("入力方式がつないでいる間と、待つうちにつなぎ直したときは合図を出さない。離れたままなら一度だけ出す")
    func idleOnlyWhileNoFrontEndIsConnected() async throws {
        let place = try Place(idleTime: 0.3)
        let idleness = Idleness()
        idleness.watch(place.server)
        var first: Client? = try await place.greetedClient()
        try await Task.sleep(for: .milliseconds(700))
        #expect(idleness.count == 0, "connected all the time")
        #expect(first != nil)
        first = nil
        try await Task.sleep(for: .milliseconds(100))
        var second: Client? = try await place.greetedClient()
        try await Task.sleep(for: .milliseconds(700))
        #expect(idleness.count == 0, "connected again before the idle time")
        #expect(await second?.key("a", context: "x")?.handled == true)
        second = nil
        try await Task.sleep(for: .milliseconds(700))
        #expect(idleness.count == 1)
        try await Task.sleep(for: .milliseconds(500))
        #expect(idleness.count == 1, "once")
        place.server.stop()
    }

    @Test("名乗る前の打鍵は断り、別の版も断る")
    func helloComesFirst() async throws {
        let place = try Place()
        let client = try place.client()
        #expect(await client.key("a", context: "x")?.error == "hello comes first")
        #expect(await client.ask(.hello) { $0.version = Protocol.version + 1 }?.error != nil)
        #expect(await client.key("a", context: "x")?.error == "hello comes first")
        #expect(await client.ask(.hello) { $0.version = Protocol.version }?.error == nil)
        #expect(await client.key("a", context: "x")?.handled == true)
        place.server.stop()
    }

    @Test("読めないメッセージにはそう答え、長すぎるメッセージの相手は切る。ほかの相手には障らない")
    func badMessages() async throws {
        let place = try Place()
        let other = try await place.greetedClient()
        let client = try place.client()
        #expect(await client.sendRaw(MessageReader.frame(Data("これは JSON ではない".utf8)))?.error != nil)
        #expect(await client.sendRaw([0xFF, 0xFF, 0xFF, 0x7F]) == nil)
        #expect(await other.key("a", context: "x")?.handled == true)
        place.server.stop()
    }

    @Test("打ったものはその入力欄にだけ現れ、Enter で確定する")
    func inputsAreApart() async throws {
        let place = try Place()
        let client = try await place.greetedClient()
        let first = await client.key("a", context: "one")
        #expect(first?.view?.preedit.map(\.text).joined() == "あ")
        let second = await client.key("i", context: "two")
        #expect(second?.view?.preedit.map(\.text).joined() == "い")
        let committed = await client.ask(.key, context: "one") { $0.key = LinuxKey(symbol: 0xFF0D) }
        #expect(committed?.handled == true)
        #expect(committed?.commits == ["あ"])
        #expect(committed?.view?.preedit.isEmpty == true)
        let left = await client.ask(.commit, context: "two")
        #expect(left?.commits == ["い"])
        place.server.stop()
    }

    @Test("同じ名前の入力欄でも、別の接続のものは別")
    func connectionsAreApart() async throws {
        let place = try Place()
        let one = try await place.greetedClient(), two = try await place.greetedClient()
        _ = await one.key("a", context: "x")
        #expect(await two.key("i", context: "x")?.view?.preedit.map(\.text).joined() == "い")
        place.server.stop()
    }

    @Test("設定はすぐに効き、書かれていないものは変えない")
    func settingsApply() async throws {
        let place = try Place()
        let client = try await place.greetedClient()
        var settings = Settings()
        settings.punctuation = .western
        settings.halfWidthSymbols = false
        let sent = settings
        #expect(await client.ask(.settings) { $0.settings = sent }?.error == nil)
        #expect(Config.PunctuationStyle().value == .periodAndComma)
        #expect(Config.TypeHalfWidthSymbols().value == false)
        #expect(await client.key(",", context: "x")?.view?.preedit.map(\.text).joined() == "，")
        var other = Settings()
        other.punctuation = .japanese
        let back = other
        _ = await client.ask(.settings) { $0.settings = back }
        #expect(Config.PunctuationStyle().value == .kutenAndToten)
        #expect(Config.TypeHalfWidthSymbols().value == false)
        Config.TypeHalfWidthSymbols().value = true
        place.server.stop()
    }

    @Test("英数にするとそのまま渡し、ひらがなに戻すと変換する")
    func modes() async throws {
        let place = try Place()
        let client = try await place.greetedClient()
        #expect(await client.ask(.mode, context: "x") { $0.mode = .latin }?.view?.mode == .latin)
        let latin = await client.key("a", context: "x")
        #expect(latin?.handled == false || latin?.commits == ["a"])
        #expect(await client.ask(.mode, context: "x") { $0.mode = .japanese }?.view?.mode == .japanese)
        #expect(await client.key("a", context: "x")?.view?.preedit.map(\.text).joined() == "あ")
        place.server.stop()
    }

    @Test("半角/全角は押すたびに英数とひらがなが入れ替わり、打っている途中なら確定してから英数になる")
    func modeToggle() async throws {
        let place = try Place()
        let client = try await place.greetedClient()
        func toggle() async -> Reply? {
            await client.ask(.key, context: "x") { $0.key = LinuxKey(symbol: 0xFF2A) }
        }
        #expect(await toggle()?.view?.mode == .latin)
        let latin = await client.key("a", context: "x")
        #expect(latin?.handled == false || latin?.commits == ["a"])
        #expect(await toggle()?.view?.mode == .japanese)
        #expect(await client.key("a", context: "x")?.view?.preedit.map(\.text).joined() == "あ")
        let off = await toggle()
        #expect(off?.view?.mode == .latin)
        #expect(off?.commits?.joined() == "あ")
        #expect(off?.view?.preedit.isEmpty == true)
        #expect(await toggle()?.view?.mode == .japanese)
        // 英数 itself keeps what is being typed, and what follows is Latin letters in it (as on the Mac)
        _ = await client.key("a", context: "x")
        // Not within half a second of the last 英数 (半角/全角 pressed it): two close together are Core's double tap
        try await Task.sleep(for: .milliseconds(700))
        let eisu = await client.ask(.key, context: "x") { $0.key = LinuxKey(symbol: 0xFF34) }
        #expect(eisu?.view?.mode == .latin)
        #expect(eisu?.commits == nil)
        #expect(await client.key("b", context: "x")?.view?.preedit.map(\.text).joined() == "あb")
        place.server.stop()
    }

    @Test("打っている間の前後の文は、打ち始めにアプリが伝えたものと、そこから確定した分。途中でアプリが伝えるものは読まない")
    @MainActor
    func surroundingWhileTyping() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-input-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options = Engine.Options(resources: folder, memory: folder.appendingPathComponent("memory", isDirectory: true))
        options.usesZenzai = false
        options.convertsInBackground = false
        let input = Input(engine: Engine(options: options))
        func press(_ character: Character, left: String, right: String = "") -> Reply {
            input.handle(LinuxKey(symbol: character.unicodeScalars.first!.value), surrounding: Surrounding(left: left, right: right))
        }
        _ = press("k", left: "前の文。", right: "後ろの文")
        // LibreOffice tells the text with what is typed in it, at the cursor
        _ = press("a", left: "前の文。ｋ")
        _ = press("n", left: "前の文。か")
        #expect(input.leftSideContext(maxCount: 30) == "前の文。")
        #expect(input.rightSideContext(maxCount: 30) == "後ろの文")
        let committed = input.handle(LinuxKey(symbol: 0xFF0D), surrounding: Surrounding(left: "前の文。かｎ", right: ""))
        let text = try #require(committed.commits?.joined())
        #expect(!text.isEmpty)
        #expect(input.leftSideContext(maxCount: 30) == "前の文。" + text)
        // The next thing typed begins with what the app tells then
        _ = press("a", left: "別の場所", right: "")
        #expect(input.leftSideContext(maxCount: 30) == "別の場所")
    }

    @Test("英数のキーで英数に、かなのキーでひらがなになる。どちらも二度押しても変わらない", arguments: [
        (0xFF30, 0xFF27), // Eisu_toggle, Hiragana_Katakana: the keys of a Japanese PC keyboard
        (0xFF34, 0xFF31) // Hangul_Hanja, Hangul: Lang2 and Lang1, as Linux names a Mac keyboard's 英数 and かな
    ] as [(UInt32, UInt32)])
    func modeKeys(eisu: UInt32, kana: UInt32) async throws {
        let place = try Place()
        let client = try await place.greetedClient()
        func press(_ symbol: UInt32) async -> Reply? {
            await client.ask(.key, context: "x") { $0.key = LinuxKey(symbol: symbol) }
        }
        #expect(await press(eisu)?.view?.mode == .latin)
        #expect(await press(eisu)?.view?.mode == .latin)
        let latin = await client.key("a", context: "x")
        #expect(latin?.handled == false || latin?.commits == ["a"])
        #expect(await press(kana)?.view?.mode == .japanese)
        #expect(await press(kana)?.view?.mode == .japanese)
        #expect(await client.key("a", context: "x")?.view?.preedit.map(\.text).joined() == "あ")
        place.server.stop()
    }
}
