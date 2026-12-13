@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@Test func rebuildCompiledUserDictionaryWritesSearchFiles() throws {
    let directoryURL = try makeTemporaryDirectoryURL()
    let charIDFileURL = try makeTemporaryCharIDFileURL(characters: "\0テストジショ")
    let entries = [
        DicdataElement(word: "テスト単語", ruby: "テスト", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5),
        DicdataElement(word: "辞書単語", ruby: "ジショ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
    ]

    try CompiledUserDictionaryStore.rebuild(entries: entries, directoryURL: directoryURL, charIDFileURL: charIDFileURL)

    #expect(CompiledUserDictionaryStore.hasCompiledDictionary(at: directoryURL))
    #expect(!FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent("metadata.json").path))
    #expect(!FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent("fallback.json").path))
}

@Test func rebuildCompiledUserDictionarySkipsUnsupportedReadings() throws {
    let directoryURL = try makeTemporaryDirectoryURL()
    let charIDFileURL = try makeTemporaryCharIDFileURL(characters: "\0テスト")
    let entries = [
        DicdataElement(word: "外字単語", ruby: "\u{10FFFF}", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
    ]

    try CompiledUserDictionaryStore.rebuild(entries: entries, directoryURL: directoryURL, charIDFileURL: charIDFileURL)

    #expect(!CompiledUserDictionaryStore.hasCompiledDictionary(at: directoryURL))
    #expect(!FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent("metadata.json").path))
    #expect(!FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent("fallback.json").path))
}

@MainActor
@Test func compiledUserDictionaryCandidatesUseExportDirectory() throws {
    guard CompiledUserDictionaryStore.defaultCharIDFileURL() != nil else {
        return
    }
    let memoryURL = try makeTemporaryDirectoryURL()
    let dictionaryURL = CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: memoryURL)
    try CompiledUserDictionaryStore.rebuild(entries: [
        DicdataElement(word: "コーシー", ruby: "コーシー", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5),
        DicdataElement(word: "Cauchy", ruby: "コーシー", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
    ], directoryURL: dictionaryURL)

    let manager = SegmentsManager(
        kanaKanjiConverter: .withDefaultDictionary(),
        applicationDirectoryURL: memoryURL,
        personalizationDirectoryURL: nil,
        context: .init(useZenzai: false)
    )
    manager.insertAtCursorPosition("こーしー", inputStyle: .direct)
    manager.requestSetCandidateWindowState(visible: true)

    switch manager.getCurrentCandidateWindow(inputState: .selecting) {
    case .selecting(let candidates, _), .composing(let candidates, _):
        let candidateTexts = candidates.map(\.text)
        #expect(candidateTexts.contains("コーシー"))
        #expect(candidateTexts.contains("Cauchy"))
    case .hidden:
        Issue.record("candidate window is hidden")
    }
}

private func makeTemporaryDirectoryURL() throws -> URL {
    let directoryURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("CompiledUserDictionaryStoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    return directoryURL
}

private func makeTemporaryCharIDFileURL(characters: String) throws -> URL {
    let directoryURL = try makeTemporaryDirectoryURL()
    let fileURL = directoryURL.appendingPathComponent("charID.chid", isDirectory: false)
    try characters.write(to: fileURL, atomically: true, encoding: .utf8)
    return fileURL
}

// The bundles in a folder, without what is inside them: a bundle's files (the dictionary's are thousands) and a bundle
// nested in a bundle are not listed; bundles in plain folders are, and hidden items are left out
@Test func bundleURLsListBundlesWithoutTheirContents() throws {
    let root = try makeTemporaryDirectoryURL()
    let fileManager = FileManager.default
    func file(_ path: String) throws {
        let url = root.appendingPathComponent(path, isDirectory: false)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }
    for index in 0 ..< 50 {
        try file("a.bundle/Dictionary/louds/file\(index).csv")
    }
    try file("a.bundle/Dictionary/louds/charID.chid")
    try file("a.bundle/inner.bundle/Dictionary/louds/charID.chid")
    try file("sub/b.bundle/data.txt")
    try file("plain/notes.txt")
    try file(".hidden.bundle/data.txt")
    try file(".hiddenfile")

    // Each as its path under the root (the temporary folder may be reached through a link: /var is /private/var)
    let found = CompiledUserDictionaryStore.bundleURLs(in: root).map { url in
        let components = url.pathComponents
        let start = (components.lastIndex(of: root.lastPathComponent) ?? -1) + 1
        return components[start...].joined(separator: "/")
    }
    #expect(found.count == 2)
    #expect(Set(found) == ["a.bundle", "sub/b.bundle"])
    #expect(CompiledUserDictionaryStore.bundleURLs(in: root.appendingPathComponent("missing", isDirectory: true)).isEmpty)
}
