@testable import Core
import Foundation
#if os(Windows)
import WinSDK
#else
import Glibc
#endif
import LinuxSupport
@testable import OguraEngine
import Testing

/// A front end: one connection (on Windows an instance of the pipe), its requests answered one by one
private final class Client: @unchecked Sendable {
    private var reader = MessageReader()
    private var count = 0

    #if os(Windows)
    private let pipe: HANDLE
    private let event: HANDLE

    init?(path: String) {
        let opened = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_OVERLAPPED), nil)
        }
        guard let opened, opened != INVALID_HANDLE_VALUE else {
            return nil
        }
        guard let event = CreateEventW(nil, true, false, nil) else {
            CloseHandle(opened)
            return nil
        }
        self.pipe = opened
        self.event = event
    }

    deinit {
        CloseHandle(self.pipe)
        CloseHandle(self.event)
    }

    /// One overlapped read or write, waited for 10 seconds at most. Nil when it failed, or did not end in time
    private func transfer(write: Bool, _ pointer: UnsafeMutableRawPointer, _ count: Int) -> Int? {
        let overlapped = UnsafeMutablePointer<OVERLAPPED>.allocate(capacity: 1)
        overlapped.initialize(to: OVERLAPPED())
        overlapped.pointee.hEvent = self.event
        defer {
            overlapped.deallocate()
        }
        let done = write ? WriteFile(self.pipe, pointer, DWORD(count), nil, overlapped) : ReadFile(self.pipe, pointer, DWORD(count), nil, overlapped)
        if !done, GetLastError() != DWORD(ERROR_IO_PENDING) {
            return nil
        }
        var transferred: DWORD = 0
        if !done, WaitForSingleObject(self.event, 10_000) != 0 {
            CancelIoEx(self.pipe, overlapped)
            _ = GetOverlappedResult(self.pipe, overlapped, &transferred, true)
            return nil
        }
        guard GetOverlappedResult(self.pipe, overlapped, &transferred, false) else {
            return nil
        }
        return Int(transferred)
    }

    private func sendAll(_ bytes: [UInt8]) -> Bool {
        var bytes = bytes
        var sent = 0
        while sent < bytes.count {
            let offset = sent
            guard let count = bytes.withUnsafeMutableBytes({ self.transfer(write: true, $0.baseAddress! + offset, $0.count - offset) }), count > 0 else {
                return false
            }
            sent += count
        }
        return true
    }

    /// The bytes that came, nil when the server ended the connection
    private func receiveSome(_ bytes: inout [UInt8]) -> Int? {
        let count = bytes.count
        return bytes.withUnsafeMutableBytes { self.transfer(write: false, $0.baseAddress!, count) }
    }
    #else
    private let descriptor: Int32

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

    private func sendAll(_ bytes: [UInt8]) -> Bool {
        send(self.descriptor, bytes, bytes.count, Int32(MSG_NOSIGNAL)) == bytes.count
    }

    /// The bytes that came, nil when the server ended the connection
    private func receiveSome(_ bytes: inout [UInt8]) -> Int? {
        let count = read(self.descriptor, &bytes, bytes.count)
        return count > 0 ? count : nil
    }
    #endif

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
        guard self.sendAll(frame) else {
            return nil
        }
        return self.receive { $0.id == id || $0.id == nil && $0.error != nil }
    }

    func sendRaw(_ bytes: [UInt8]) async -> Reply? {
        await Task.detached {
            _ = self.sendAll(bytes)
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
            guard let count = self.receiveSome(&bytes), count > 0 else {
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
        #if os(Windows)
        // A pipe of its own
        self.path = #"\\.\pipe\ogura-server-test-"# + UUID().uuidString
        #else
        self.path = folder.appendingPathComponent("run/engine.sock").path
        #endif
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
    #if os(Linux)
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
    #endif

    #if os(Windows)
    @Test("パイプを開けるのは、同じユーザーとシステムだけ")
    func pipeIsPrivate() throws {
        let place = try Place()
        let sid = try #require(Listener.userSID())
        // What the pipe's access rules say, read from a client's end
        let opened = place.path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(READ_CONTROL), 0, nil, DWORD(OPEN_EXISTING), 0, nil)
        }
        let pipe = try #require(opened.flatMap { $0 == INVALID_HANDLE_VALUE ? nil : $0 })
        defer { CloseHandle(pipe) }
        var descriptor: PSECURITY_DESCRIPTOR?
        try #require(GetSecurityInfo(pipe, SE_KERNEL_OBJECT, SECURITY_INFORMATION(DACL_SECURITY_INFORMATION), nil, nil, nil, nil, &descriptor) == 0)
        defer { LocalFree(descriptor) }
        // A descriptor's DACL as SDDL. Windows writes some SIDs as an alias (the built-in Administrator's as LA), so the
        // rules expected are written by the same conversion as the pipe's
        func rules(of descriptor: PSECURITY_DESCRIPTOR?) throws -> String {
            var text: LPWSTR?
            try #require(ConvertSecurityDescriptorToStringSecurityDescriptorW(descriptor, DWORD(SDDL_REVISION_1), SECURITY_INFORMATION(DACL_SECURITY_INFORMATION), &text, nil))
            defer { LocalFree(text) }
            return String(decodingCString: try #require(text), as: UTF16.self)
        }
        // Protected, and two allow rules only: the user's and the system's, with generic access as Windows keeps it for
        // a file (FA)
        var expected: PSECURITY_DESCRIPTOR?
        let made = "D:P(A;;FA;;;\(sid))(A;;FA;;;SY)".withCString(encodedAs: UTF16.self) {
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &expected, nil)
        }
        try #require(made)
        defer { LocalFree(expected) }
        let wanted = try rules(of: expected)
        #expect(wanted.hasPrefix("D:P(A;;FA;;;") && wanted.hasSuffix(")(A;;FA;;;SY)"))
        #expect(try rules(of: descriptor) == wanted)
        place.server.stop()
    }
    #endif

    @Test("同じ場所に 2 つめのサーバは立たない")
    func onlyOneServer() throws {
        let place = try Place()
        let second = Server(engine: Engine(options: Engine.Options(resources: URL(fileURLWithPath: "/nonexistent"), memory: FileManager.default.temporaryDirectory.appendingPathComponent("ogura-\(UUID().uuidString)"))), path: place.path)
        #expect(throws: Server.Failure.self) {
            try second.start()
        }
        #if os(Windows)
        // The first instance of the pipe is refused while the server has one
        do {
            try second.start()
        } catch Server.Failure.alreadyRunning {
        } catch {
            Issue.record("not alreadyRunning: \(error)")
        }
        #endif
        place.server.stop()
    }

    #if os(Linux)
    // On Windows the one-server lock is ServerLock's (WindowsTests)
    @Test("先に取った 1 つだけの鍵（--gpu の確かめの間）: 持っている間は 2 つめが取れず、そのサーバは鍵を持ったまま立ち、ほかは立たない")
    func lockTakenBeforeTheStart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-server-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("run/engine.sock").path
        let lock = try #require(Server.takeLock(path: path))
        #expect(Server.takeLock(path: path) == nil)
        var options = Engine.Options(resources: folder, memory: folder.appendingPathComponent("memory", isDirectory: true))
        options.usesZenzai = false
        let server = Server(engine: Engine(options: options), path: path, lock: lock)
        try server.start()
        #expect(Client(path: path) != nil)
        #expect(Server.takeLock(path: path) == nil)
        let second = Server(engine: Engine(options: options), path: path)
        #expect(throws: Server.Failure.self) {
            try second.start()
        }
        server.stop()
    }
    #endif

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

    @Test("変換・無変換で入力を切り替える設定は、送られるとすぐに効き、convert で元に戻る。書かれていなければ変えない")
    func henkanKeysSetting() async throws {
        let place = try Place()
        let client = try await place.greetedClient()
        func press(_ symbol: UInt32, _ context: String) async -> Reply? {
            await client.ask(.key, context: context) { $0.key = LinuxKey(symbol: symbol) }
        }
        func send(_ henkanKeys: Settings.HenkanKeys?) async {
            var settings = Settings()
            settings.henkanKeys = henkanKeys
            let sent = settings
            #expect(await client.ask(.settings) { $0.settings = sent }?.error == nil)
        }
        // Today's: 無変換 with nothing typed is the app's
        #expect(await press(0xFF22, "a")?.handled == false)
        await send(.switchMode)
        #expect(await press(0xFF22, "b")?.view?.mode == .latin)
        #expect(await press(0xFF23, "b")?.view?.mode == .japanese)
        // Other settings sent alone leave it as it is
        await send(nil)
        #expect(await press(0xFF22, "c")?.view?.mode == .latin)
        await send(.convert)
        #expect(await press(0xFF22, "d")?.handled == false)
        place.server.stop()
    }
}

/// 変換 and 無変換 that switch the mode do what かな and 英数 do, in each state of the input: the same reply from two
/// engines alike, one pressing 変換 or 無変換 with the setting on, the other かな or 英数
@Suite("変換・無変換で入力を切り替える")
@MainActor
struct HenkanKeysTests {
    enum State: String, CaseIterable {
        case empty, composing, converting
    }

    private static func input(_ henkanKeys: Settings.HenkanKeys?) throws -> Input {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-henkan-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options = Engine.Options(resources: folder, memory: folder.appendingPathComponent("memory", isDirectory: true))
        options.usesZenzai = false
        options.convertsInBackground = false
        let engine = Engine(options: options)
        var settings = Settings()
        settings.henkanKeys = henkanKeys
        engine.apply(settings)
        return engine.makeInput()
    }

    /// The replies to the steps of `state`, the key, and "ka" and Enter after it
    private static func replies(_ henkanKeys: Settings.HenkanKeys?, state: State, key: UInt32) throws -> [Reply] {
        let input = try Self.input(henkanKeys)
        var replies: [Reply] = []
        func press(_ symbol: UInt32) {
            replies.append(input.handle(LinuxKey(symbol: symbol), surrounding: nil))
        }
        if state != .empty {
            "kisya".unicodeScalars.forEach { press($0.value) }
        }
        if state == .converting {
            press(0x20)
        }
        press(key)
        "ka".unicodeScalars.forEach { press($0.value) }
        press(0xFF0D)
        return replies
    }

    @Test("変換はかなのキー、無変換は英数のキーと同じ", arguments: State.allCases)
    func alias(state: State) throws {
        #expect(try Self.replies(.switchMode, state: state, key: 0xFF23) == Self.replies(nil, state: state, key: 0xFF31))
        #expect(try Self.replies(.switchMode, state: state, key: 0xFF22) == Self.replies(nil, state: state, key: 0xFF34))
    }

    @Test("書かれていないときと convert は今までどおり（変換は Space、無変換はカタカナ）", arguments: State.allCases)
    func unchanged(state: State) throws {
        for key: UInt32 in [0xFF23, 0xFF22] {
            #expect(try Self.replies(.convert, state: state, key: key) == Self.replies(nil, state: state, key: key))
        }
        if state != .empty {
            #expect(try Self.replies(nil, state: state, key: 0xFF23) == Self.replies(nil, state: state, key: 0x20))
        }
    }
}

