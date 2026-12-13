import Core
import CoreML
import Foundation
import MLXLMCommon

/// A `ReadingJudge` run by Core ML on the Neural Engine: a small encoder (a ModernBERT-Ja reranker trained on readings)
/// whose model takes `input_ids` and `attention_mask` of a fixed length and gives `score`. The capital head (see
/// `ReadingJudge.capitalScores`) is a model of its own beside it, with the same inputs, that gives `score_alone`; so is
/// the model for whole readings (see `ReadingJudge.wholeScores`), which gives `score` as the judge's does. The directory
/// holds the model (model.mlmodelc as compiled, or model.mlpackage to compile), the capital head when there is one
/// (capital.mlmodelc or capital.mlpackage), the model for whole readings when there is one (whole.mlmodelc or
/// whole.mlpackage) and the tokenizer of all of them (tokenizer.json, tokenizer_config.json)
public final class CoreMLReadingJudge: ReadingJudge, @unchecked Sendable {
    private let model: MLModel
    private let tokenizer: any MLXLMCommon.Tokenizer
    private let length: Int
    private let padToken: Int
    /// The model that gives `score_alone` (see `ReadingJudge.capitalScores`): the capital head's own, else the judge's
    /// model when it has that output too, else none
    private let capitalModel: MLModel?
    /// The model that gives `score` for whole readings (see `ReadingJudge.wholeScores`), when the directory has one
    private let wholeModel: MLModel?
    private let lock = NSLock()

    /// Loads the model in `directory` and waits for it
    public convenience init(directory: URL) throws {
        let loaded = Loaded()
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                loaded.result = .success(try await Self.files(in: directory))
            } catch {
                loaded.result = .failure(error)
            }
            semaphore.signal()
        }
        semaphore.wait()
        guard let result = loaded.result else {
            throw ContinuationError.failed("判定のモデルを読み込めませんでした")
        }
        let files = try result.get()
        try self.init(tokenizer: files.tokenizer, compiledModel: files.model, capitalModel: files.capital, wholeModel: files.whole)
    }

    /// Loads the model in `directory`
    public static func load(directory: URL) async throws -> CoreMLReadingJudge {
        let files = try await Self.files(in: directory)
        return try CoreMLReadingJudge(tokenizer: files.tokenizer, compiledModel: files.model, capitalModel: files.capital, wholeModel: files.whole)
    }

    /// What a judge's directory holds: the tokenizer, the model compiled, and the capital head and the model for whole
    /// readings compiled when the directory has them
    private struct Files {
        let tokenizer: any MLXLMCommon.Tokenizer
        let model: URL
        let capital: URL?
        let whole: URL?
    }

    /// The files in `directory`, the models as shipped or compiled now
    private static func files(in directory: URL) async throws -> Files {
        let tokenizer = try await TransformersTokenizerLoader().load(from: directory)
        func compiled(_ name: String) async throws -> URL? {
            let shipped = directory.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
            if FileManager.default.fileExists(atPath: shipped.path) {
                return shipped
            }
            let package = directory.appendingPathComponent("\(name).mlpackage")
            return FileManager.default.fileExists(atPath: package.path) ? try await MLModel.compileModel(at: package) : nil
        }
        guard let model = try await compiled("model") else {
            throw ContinuationError.failed("判定のモデルがありません")
        }
        return Files(tokenizer: tokenizer, model: model, capital: try await compiled("capital"), whole: try await compiled("whole"))
    }

    private init(tokenizer: any MLXLMCommon.Tokenizer, compiledModel compiled: URL, capitalModel capital: URL?, wholeModel whole: URL?) throws {
        let configuration = MLModelConfiguration()
        // Not the CPU alone: the models are in fp16, which overflows there
        configuration.computeUnits = .cpuAndNeuralEngine
        let model = try MLModel(contentsOf: compiled, configuration: configuration)
        guard let length = Self.length(of: model), let padToken = tokenizer.convertTokenToId("<pad>") else {
            throw ContinuationError.failed("判定のモデルの形が分かりません")
        }
        self.model = model
        self.tokenizer = tokenizer
        self.length = length
        self.padToken = padToken
        if let capital {
            let head = try MLModel(contentsOf: capital, configuration: configuration)
            guard Self.length(of: head) == length, head.modelDescription.outputDescriptionsByName["score_alone"] != nil else {
                throw ContinuationError.failed("大文字の判定のモデルの形が分かりません")
            }
            self.capitalModel = head
        } else {
            self.capitalModel = model.modelDescription.outputDescriptionsByName["score_alone"] != nil ? model : nil
        }
        if let whole {
            let wholeModel = try MLModel(contentsOf: whole, configuration: configuration)
            guard Self.length(of: wholeModel) == length, wholeModel.modelDescription.outputDescriptionsByName["score"] != nil else {
                throw ContinuationError.failed("読み全体の判定のモデルの形が分かりません")
            }
            self.wholeModel = wholeModel
        } else {
            self.wholeModel = nil
        }
    }

    /// How many tokens `model` takes
    private static func length(of model: MLModel) -> Int? {
        model.modelDescription.inputDescriptionsByName["input_ids"]?.multiArrayConstraint?.shape.last?.intValue
    }

    public func scores(of readings: [String]) -> [Float]? {
        self.outputs(of: readings, named: "score", by: self.model)
    }

    public func capitalScores(of readings: [String]) -> [Float]? {
        self.capitalModel.flatMap { self.outputs(of: readings, named: "score_alone", by: $0) }
    }

    public var judgesWholeReadings: Bool {
        self.wholeModel != nil
    }

    public func wholeScores(of readings: [String]) -> [Float]? {
        self.wholeModel.flatMap { self.outputs(of: readings, named: "score", by: $0) }
    }

    /// The output `name` of `model` for each of `readings`
    private func outputs(of readings: [String], named name: String, by model: MLModel) -> [Float]? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        var scores: [Float] = []
        for reading in readings {
            let tokens = self.tokens(of: reading)
            guard let ids = try? MLMultiArray(shape: [1, NSNumber(value: self.length)], dataType: .int32),
                  let mask = try? MLMultiArray(shape: [1, NSNumber(value: self.length)], dataType: .int32) else {
                return nil
            }
            for index in 0 ..< self.length {
                ids[index] = NSNumber(value: index < tokens.count ? tokens[index] : self.padToken)
                mask[index] = NSNumber(value: index < tokens.count ? 1 : 0)
            }
            guard let input = try? MLDictionaryFeatureProvider(dictionary: ["input_ids": ids, "attention_mask": mask]),
                  let output = try? model.prediction(from: input),
                  let score = output.featureValue(for: name)?.multiArrayValue?[0].floatValue else {
                return nil
            }
            scores.append(score)
        }
        return scores
    }

    /// The tokens of `reading` with the start and end tokens, cut to the model's length from the start: the end of the
    /// input is where it is being typed
    public func tokens(of reading: String) -> [Int] {
        let tokens = self.tokenizer.encode(text: reading, addSpecialTokens: true)
        guard tokens.count > self.length, let first = tokens.first else {
            return tokens
        }
        return [first] + tokens.suffix(self.length - 1)
    }

    /// The files loaded by the task `init` waits for
    private final class Loaded: @unchecked Sendable {
        var result: Result<Files, any Error>?
    }
}
