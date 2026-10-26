import Core
import Foundation
import LinuxSupport
import Tokenizers

/// The reading judge run by ONNX Runtime on the processor: the same weights as the Mac's Core ML model (see
/// tools/reading-judge), with the capital head's output `score_alone` when the model has it (see
/// `ReadingJudge.capitalScores`). Loads in the background: it scores nothing until it is ready, as on the Mac
public final class OnnxReadingJudge: ReadingJudge, @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: Loaded?

    private final class Loaded {
        let runtime: OpaquePointer
        let tokenizer: any Tokenizers.Tokenizer
        /// Whether the model gives `score_alone`
        let hasCapitalHead: Bool

        init(runtime: OpaquePointer, tokenizer: any Tokenizers.Tokenizer) {
            self.runtime = runtime
            self.tokenizer = tokenizer
            self.hasCapitalHead = ogura_judge_has_output(runtime, "score_alone")
        }

        deinit {
            ogura_judge_close(self.runtime)
        }
    }

    /// The longest reading the model was trained on, in tokens
    static let length = 64

    /// Starts loading the model in `directory` (judge.onnx and its tokenizer). Nil when it is not there
    public init?(directory: URL, threads: Int = 2, inBackground: Bool = true) {
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("judge.onnx").path) else {
            return nil
        }
        let load: @Sendable () -> Void = { [weak self] in
            guard let loaded = Self.load(directory: directory, threads: threads) else {
                return
            }
            self?.lock.withLock {
                self?.loaded = loaded
            }
        }
        if inBackground {
            DispatchQueue.global(qos: .utility).async(execute: load)
        } else {
            load()
        }
    }

    private static func load(directory: URL, threads: Int) -> Loaded? {
        guard let tokenizer = loadUnigramTokenizer(in: directory),
              let runtime = ogura_judge_open(directory.appendingPathComponent("judge.onnx").path, Int32(threads)) else {
            return nil
        }
        return Loaded(runtime: runtime, tokenizer: tokenizer)
    }

    public func scores(of readings: [String]) -> [Float]? {
        self.outputs(of: readings, named: "score")
    }

    public func capitalScores(of readings: [String]) -> [Float]? {
        self.outputs(of: readings, named: "score_alone")
    }

    /// The model's output `name` for each of `readings`. Nil before the model is loaded, and for `score_alone` when the
    /// model has no capital head
    private func outputs(of readings: [String], named name: String) -> [Float]? {
        self.lock.withLock {
            guard let loaded = self.loaded, name != "score_alone" || loaded.hasCapitalHead else {
                return nil
            }
            var scores: [Float] = []
            for reading in readings {
                let ids = Self.tokens(of: reading, with: loaded.tokenizer).map(Int64.init)
                var score: Float = 0
                guard ogura_judge_score(loaded.runtime, ids, ids.count, name, &score) else {
                    return nil
                }
                scores.append(score)
            }
            return scores
        }
    }

    /// The tokens of `reading`, for tests
    public func tokens(of reading: String) -> [Int]? {
        self.lock.withLock {
            self.loaded.map { Self.tokens(of: reading, with: $0.tokenizer) }
        }
    }

    /// The tokens of `reading` with the start and end tokens, cut to the model's length from the start: the end of the
    /// input is where it is being typed
    private static func tokens(of reading: String, with tokenizer: any Tokenizers.Tokenizer) -> [Int] {
        let tokens = tokenizer.encode(text: reading, addSpecialTokens: true)
        guard tokens.count > Self.length, let first = tokens.first else {
            return tokens
        }
        return [first] + tokens.suffix(Self.length - 1)
    }
}
