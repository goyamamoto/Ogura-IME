// What only Windows has: the pipe's name, the server's lock and the user's folders
#if os(Windows)
@testable import Core
import Foundation
@testable import OguraEngine
import Testing

@Suite("Windows のパイプの名前、サーバの錠、ユーザーのフォルダ")
struct WindowsTests {
    @Test("パイプの名前はユーザーの SID から決まり、テキスト サービスが開く名前と同じ")
    func pipeName() throws {
        #expect(Listener.pipeName(sid: "S-1-5-21-1111111111-2222222222-3333333333-1001") == #"\\.\pipe\ogura-engine-S-1-5-21-1111111111-2222222222-3333333333-1001"#)
        let sid = try #require(Listener.userSID())
        #expect(sid.hasPrefix("S-1-5-"))
        // As the Windows text service: OGURA_PIPE when it names one
        let named = ProcessInfo.processInfo.environment["OGURA_PIPE"].flatMap { $0.isEmpty ? nil : $0 }
        #expect(Listener.defaultPath() == named ?? Listener.pipeName(sid: sid))
    }

    @Test("サーバの錠の名前はパイプの名前から決まり、テキスト サービスが見る名前と同じ")
    func lockName() {
        // As the Windows text service names it
        #expect(ServerLock.name(pipe: #"\\.\pipe\ogura-engine-S-1-5-21-1-2-3-1001"#) == #"Local\ogura-server-ogura-engine-S-1-5-21-1-2-3-1001"#)
        #expect(ServerLock.name(pipe: #"\\.\pipe\a\b"#) == #"Local\ogura-server-a_b"#)
        #expect(ServerLock.name(pipe: "plain") == #"Local\ogura-server-plain"#)
    }

    @Test("錠を取ったサーバが動いている間、ほかのサーバは取れない。取ったサーバが離さずに終わった錠は、次のサーバが取れる")
    func lockIsOneServers() {
        let pipe = #"\\.\pipe\ogura-test-lock-"# + UUID().uuidString
        // The first server: a thread of its own, which holds the lock until told to end
        let taken = DispatchSemaphore(value: 0), end = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var first: ServerLock.Outcome?
        let thread = Thread {
            first = ServerLock.take(pipe: pipe)
            taken.signal()
            end.wait()
            ended.signal()
        }
        thread.start()
        taken.wait()
        #expect(first == .taken)
        #expect(ServerLock.take(pipe: pipe) == .held)
        // Another pipe has a lock of its own
        let other = #"\\.\pipe\ogura-test-lock-"# + UUID().uuidString
        let otherDone = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var second: ServerLock.Outcome?
        Thread {
            second = ServerLock.take(pipe: other)
            otherDone.signal()
        }.start()
        otherDone.wait()
        #expect(second == .taken)
        // The first ends without letting go: the lock is abandoned, and the next takes it
        end.signal()
        ended.wait()
        Thread.sleep(forTimeInterval: 0.2)
        let thirdDone = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var third: ServerLock.Outcome?
        Thread {
            third = ServerLock.take(pipe: pipe)
            thirdDone.signal()
        }.start()
        thirdDone.wait()
        #expect(third == .taken)
    }

    @Test("ドライブからのパスと共有のパスだけを絶対のパスとする")
    func absolutePaths() {
        for path in [#"C:\Users\x"#, "C:/Users/x", #"d:\"#, #"\\server\share"#, "//server/share", #"\\?\C:\long"#] {
            #expect(WindowsDirectory.isAbsolute(path), "\(path)")
        }
        for path in ["", "C:", "C:relative", #"relative\path"#, #"\rooted-without-drive"#, "%APPDATA%"] {
            #expect(!WindowsDirectory.isAbsolute(path), "\(path)")
        }
    }

    @Test("フォルダは環境変数のものを使い、ないときや絶対のパスでないときはユーザーのプロファイルの下")
    func folders() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(WindowsDirectory.localData(environment: ["LOCALAPPDATA": #"D:\Data\Local"#]) == URL(fileURLWithPath: #"D:\Data\Local"#, isDirectory: true))
        #expect(WindowsDirectory.roamingData(environment: ["APPDATA": #"D:\Data\Roaming"#]) == URL(fileURLWithPath: #"D:\Data\Roaming"#, isDirectory: true))
        #expect(WindowsDirectory.localData(environment: [:]) == home.appendingPathComponent("AppData", isDirectory: true).appendingPathComponent("Local", isDirectory: true))
        #expect(WindowsDirectory.roamingData(environment: ["APPDATA": "relative"]) == home.appendingPathComponent("AppData", isDirectory: true).appendingPathComponent("Roaming", isDirectory: true))
    }

    @Test("学習は %LOCALAPPDATA%\\Ogura、設定と単語は %APPDATA%\\Ogura、モデルは OGURA_RESOURCES かプログラムの隣の resources")
    func oguraFolders() throws {
        let local = WindowsDirectory.localData().appendingPathComponent("Ogura", isDirectory: true)
        let roaming = WindowsDirectory.roamingData().appendingPathComponent("Ogura", isDirectory: true)
        #expect(AppContainer.memoryDirectoryURL() == local.appendingPathComponent("memory", isDirectory: true))
        #expect(AppContainer.personalizationDirectoryURL() == local.appendingPathComponent("p13n_v1", isDirectory: true))
        #expect(AppContainer.settingsDirectoryURL() == roaming)
        #expect(UserDictionaryFile.defaultURL() == roaming.appendingPathComponent("dictionary.tsv", isDirectory: false))
        // The variables of this process: what Windows sets for the user
        let environment = ProcessInfo.processInfo.environment
        let localAppData = try #require(environment["LOCALAPPDATA"])
        #expect(local == URL(fileURLWithPath: localAppData, isDirectory: true).appendingPathComponent("Ogura", isDirectory: true))
        #expect(AppContainer.resourcesDirectoryURL(environment: ["OGURA_RESOURCES": #"E:\models"#]) == URL(fileURLWithPath: #"E:\models"#, isDirectory: true))
        #expect(AppContainer.resourcesDirectoryURL(environment: [:]) == AppContainer.programDirectoryURL().appendingPathComponent("resources", isDirectory: true))
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: AppContainer.programDirectoryURL().path, isDirectory: &isFolder) && isFolder.boolValue)
    }
}
#endif
