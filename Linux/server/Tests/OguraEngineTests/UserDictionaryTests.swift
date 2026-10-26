@testable import Core
import Foundation
@testable import OguraEngine
import Testing

@Suite("ユーザ辞書のファイル", .serialized)
@MainActor
struct UserDictionaryTests {
    private let folder: URL

    init() throws {
        // The folder stays where it is
        self.folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-dictionary-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    @Test("よみと単語をタブで区切った行だけを読み、Mozc の書き出しの余りとコメントは飛ばす")
    func linesAreRead() {
        let entries = UserDictionaryFile.entries(of: """
        # コメント
        ! Google 日本語入力の書き出しの頭
        さとうはなこ\t佐藤花子\t固有名詞\t例
        おぐらかいはつ\tOgura 開発

        タブのない行
        \t読みのない行
        よみだけ\t
        """)
        #expect(entries.map(\.reading) == ["さとうはなこ", "おぐらかいはつ"])
        #expect(entries.map(\.word) == ["佐藤花子", "Ogura 開発"])
    }

    @Test("同じファイルは一度だけ読み、書き直すと読み直し、消えれば空にする")
    func fileIsWatched() throws {
        let url = self.folder.appendingPathComponent("dictionary.tsv")
        var file = UserDictionaryFile(url: url)
        #expect(file.changedEntries() == nil)
        try "あ\t亜\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(file.changedEntries()?.count == 1)
        #expect(file.changedEntries() == nil)
        try "あ\t亜\nい\t伊\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(file.changedEntries()?.count == 2)
        try FileManager.default.moveItem(at: url, to: self.folder.appendingPathComponent("moved.tsv"))
        #expect(file.changedEntries()?.isEmpty == true)
        #expect(file.changedEntries() == nil)
    }

    @Test("書いた単語が変換に現れ、打っている間に書き足した単語は次の入力から現れる")
    func wordsAreConverted() throws {
        let url = self.folder.appendingPathComponent("dictionary.tsv")
        try "みしらぬよみ\t見知らぬ読みの語\n".write(to: url, atomically: true, encoding: .utf8)
        var options = Engine.Options(resources: self.folder, memory: self.folder.appendingPathComponent("memory", isDirectory: true))
        options.dictionary = url
        options.usesZenzai = false
        options.convertsInBackground = false
        let engine = Engine(options: options)
        let input = engine.makeInput()
        func candidates(_ keys: String) -> [String] {
            for key in keys.unicodeScalars {
                _ = input.handle(LinuxKey(symbol: key.value), surrounding: nil)
            }
            _ = input.handle(LinuxKey(symbol: 0x20), surrounding: nil)
            let shown = input.handle(LinuxKey(symbol: 0x20), surrounding: nil).view
            _ = input.commit()
            return (shown?.candidates.map(\.text) ?? []) + [shown?.preedit.map(\.text).joined() ?? ""]
        }
        #expect(candidates("mishiranuyomi").contains("見知らぬ読みの語"))
        #expect(!candidates("ayashiiyomi").contains("妖しい読みの語"))
        try "みしらぬよみ\t見知らぬ読みの語\nあやしいよみ\t妖しい読みの語\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(candidates("ayashiiyomi").contains("妖しい読みの語"))
    }
}
