import Core
import Foundation
import LinuxSupport
import Tokenizers

/// The reading judge run by ONNX Runtime on the processor: the same weights as the Mac's Core ML models (see
/// tools/reading-judge), with the capital head's output `score_alone` when the model has it (see
/// `ReadingJudge.capitalScores`), and the model for whole readings when the directory has it (whole.onnx; see
/// `ReadingJudge.wholeScores`). That one is a file of its own, as on the Mac: ONNX Runtime runs every node of a model
/// whichever outputs are asked for. Loads in the background: it scores nothing until it is ready, as on the Mac
public final class OnnxReadingJudge: ReadingJudge, @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: Loaded?

    private final class Loaded {
        let runtime: OpaquePointer
        let tokenizer: any Tokenizers.Tokenizer
        /// Whether the model gives `score_alone`
        let hasCapitalHead: Bool
        /// The model for whole readings, which gives `score`, when the directory has it
        let whole: OpaquePointer?

        init(runtime: OpaquePointer, tokenizer: any Tokenizers.Tokenizer, whole: OpaquePointer?) {
            self.runtime = runtime
            self.tokenizer = tokenizer
            self.hasCapitalHead = ogura_judge_has_output(runtime, "score_alone")
            if let whole, !ogura_judge_has_output(whole, "score") {
                ogura_judge_close(whole)
                self.whole = nil
            } else {
                self.whole = whole
            }
        }

        deinit {
            ogura_judge_close(self.runtime)
            if let whole = self.whole {
                ogura_judge_close(whole)
            }
        }
    }

    /// The longest reading the model was trained on, in tokens
    static let length = 64

    /// Starts loading the model in `directory` (judge.onnx and its tokenizer, and whole.onnx when it is there). Nil when
    /// judge.onnx is not there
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
        let whole = directory.appendingPathComponent("whole.onnx")
        let wholeRuntime = FileManager.default.fileExists(atPath: whole.path) ? ogura_judge_open(whole.path, Int32(threads)) : nil
        return Loaded(runtime: runtime, tokenizer: tokenizer, whole: wholeRuntime)
    }

    public func scores(of readings: [String]) -> [Float]? {
        self.outputs(of: readings, named: "score")
    }

    public func capitalScores(of readings: [String]) -> [Float]? {
        self.outputs(of: readings, named: "score_alone")
    }

    public var judgesWholeReadings: Bool {
        self.lock.withLock {
            self.loaded?.whole != nil
        }
    }

    public func wholeScores(of readings: [String]) -> [Float]? {
        self.outputs(of: readings, named: "score", whole: true)
    }

    /// The output `name` of the judge's model, or of the model for whole readings when `whole`, for each of `readings`.
    /// Nil before the models are loaded, for `score_alone` when the judge's model has no capital head, and for whole
    /// readings when there is no model for them
    private func outputs(of readings: [String], named name: String, whole: Bool = false) -> [Float]? {
        self.lock.withLock {
            guard let loaded = self.loaded, name != "score_alone" || loaded.hasCapitalHead,
                  let runtime = whole ? loaded.whole : loaded.runtime else {
                return nil
            }
            var scores: [Float] = []
            for reading in readings {
                let ids = Self.tokens(of: reading, with: loaded.tokenizer).map(Int64.init)
                var score: Float = 0
                guard ogura_judge_score(runtime, ids, ids.count, name, &score) else {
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
