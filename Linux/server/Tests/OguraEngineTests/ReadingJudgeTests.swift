import Core
import Foundation
@testable import OguraEngine
import Testing

/// The models of OGURA_RESOURCES, when it names a folder with the reading judge (the test of a folder's name)
private let judgeFolderOfEnvironment: URL? = ProcessInfo.processInfo.environment["OGURA_RESOURCES"].map {
    URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("ReadingJudge", isDirectory: true)
}.flatMap { FileManager.default.fileExists(atPath: $0.appendingPathComponent("judge.onnx").path) ? $0 : nil }

/// The judge of the models folder (OGURA_RESOURCES, else the installed one): the tests that need its models are skipped
/// where they are not there
private let judgeFolder = AppContainer.resourcesDirectoryURL().appendingPathComponent("ReadingJudge", isDirectory: true)
private let hasModels = ["judge.onnx", "whole.onnx", "tokenizer.json"].allSatisfy {
    FileManager.default.fileExists(atPath: judgeFolder.appendingPathComponent($0).path)
}

@Suite("読みの判定機")
struct ReadingJudgeTests {
    @Test("日本語の名前のフォルダからも判定機を開き、読みに点をつける（OGURA_RESOURCES のモデルで）", .enabled(if: judgeFolderOfEnvironment != nil))
    func judgeOpensAndScores() throws {
        let source = try #require(judgeFolderOfEnvironment)
        // The path goes to ONNX Runtime in UTF-8 on Linux and in UTF-16 on Windows
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-判定機-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["judge.onnx", "tokenizer.json", "tokenizer_config.json", "special_tokens_map.json"] {
            let from = source.appendingPathComponent(name), to = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: from.path) else {
                continue
            }
            // A link where the system lets one be made: the model is large
            if (try? FileManager.default.linkItem(at: from, to: to)) == nil {
                try FileManager.default.copyItem(at: from, to: to)
            }
        }
        let judge = try #require(OnnxReadingJudge(directory: folder, inBackground: false))
        let scores = try #require(judge.scores(of: ["きょうはいいてんきです", "ｋｙｏｕｈａ"]))
        #expect(scores.count == 2)
        let finite = scores.allSatisfy { $0.isFinite }
        #expect(finite)
        let tokens = try #require(judge.tokens(of: "きょう"))
        #expect(tokens.count > 2)
    }

    @Test("読み全体のモデルがあれば読み全体の点を返す。書き出した ONNX を Python で計算した値と同じ", .enabled(if: hasModels))
    func wholeScores() throws {
        let judge = try #require(OnnxReadingJudge(directory: judgeFolder, inBackground: false))
        #expect(judge.judgesWholeReadings)
        // Scored on the Mac by ONNX Runtime in Python with the shipped tokenizer (tools/reading-judge/compare_whole.py)
        let expected: [(String, Float)] = [
            ("Goがわのもんだい", -12.2574), ("Gogawaのもんだい", 9.1808), ("あん2ですすめましょう", 1.3027), ("ann2で…", -11.1861)
        ]
        let scores = try #require(judge.wholeScores(of: expected.map(\.0)))
        #expect(scores.count == expected.count)
        for (score, (reading, value)) in zip(scores, expected) {
            #expect(abs(score - value) < 0.01, "\(reading): \(score)")
        }
        // The judge's own score stays that of judge.onnx
        let first = try #require(judge.scores(of: ["ann2ですすめましょう"])?.first)
        #expect(abs(first - 4.8982) < 0.01)
    }

    @Test("読み全体のモデルがなければ、読み全体の比較はせず点も返さない。ほかの点は返す", .enabled(if: hasModels))
    func withoutWholeModel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ogura-judge-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
        }
        for name in ["judge.onnx", "tokenizer.json", "tokenizer_config.json", "special_tokens_map.json"] {
            let file = judgeFolder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: file)
            }
        }
        let judge = try #require(OnnxReadingJudge(directory: folder, inBackground: false))
        #expect(!judge.judgesWholeReadings)
        #expect(judge.wholeScores(of: ["あん2ですすめましょう"]) == nil)
        #expect(judge.scores(of: ["あん2ですすめましょう"])?.count == 1)
        #expect(judge.capitalScores(of: ["Goがわのもんだい"])?.count == 1)
    }

    @Test("判定機のファイルがなければ判定機はない")
    func withoutJudge() {
        #expect(OnnxReadingJudge(directory: URL(fileURLWithPath: "/nonexistent"), inBackground: false) == nil)
    }
}
