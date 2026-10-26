import Foundation
import KanaKanjiConverterModule
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Where the words of converted text start, for cutting the converter's phrase entries into words (see
/// `SegmentsManager.firstClause(of:)`)
enum WordBoundaries {
    /// The offsets in the joined text of `pieces` where a word starts
    static func starts(in pieces: [DicdataElement]) -> Set<Int> {
        #if canImport(NaturalLanguage)
        return Self.starts(in: pieces.map(\.word).joined())
        #else
        return Self.starts(in: pieces, cuts: PhraseCuts.shared)
        #endif
    }

    #if canImport(NaturalLanguage)
    /// The words of `text`, as the system's tokenizer finds them
    private static func starts(in text: String) -> Set<Int> {
        var boundaries: Set<Int> = []
        let tagger = NLTagger(tagSchemes: [.tokenType])
        tagger.string = text
        tagger.setLanguage(.japanese, range: text.startIndex ..< text.endIndex)
        tagger.enumerateTags(in: text.startIndex ..< text.endIndex, unit: .word, scheme: .tokenType, options: []) { _, range in
            boundaries.insert(text.distance(from: text.startIndex, to: range.lowerBound))
            return true
        }
        return boundaries
    }
    #endif

    /// Each piece starts a word, and the phrases among them are cut where `cuts` says
    static func starts(in pieces: [DicdataElement], cuts: PhraseCuts?) -> Set<Int> {
        var boundaries: Set<Int> = []
        var offset = 0
        for piece in pieces {
            boundaries.insert(offset)
            for cut in cuts?.offsets(word: piece.word, ruby: piece.ruby) ?? [] {
                boundaries.insert(offset + cut)
            }
            offset += piece.word.count
        }
        return boundaries
    }
}

/// Where the phrase entries of the converter's dictionaries are cut into words, made from the dictionaries themselves:
/// the likeliest run of their one-word entries that writes the phrase with its reading and has its part-of-speech ids at
/// the two ends. For systems without a tokenizer for Japanese
final class PhraseCuts: Sendable {
    /// The table in use, set once when the input method starts
    nonisolated(unsafe) static var shared: PhraseCuts?

    /// The offsets for each "word\treading"
    private let table: [String: [Int]]

    /// Reads a file of lines `word<TAB>reading<TAB>offsets` (offsets with commas between them). Nil when there is none
    init?(contentsOf url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        var table: [String: [Int]] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3 else {
                continue
            }
            table["\(fields[0])\t\(fields[1])"] = fields[2].split(separator: ",").compactMap { Int($0) }
        }
        self.table = table
    }

    /// The offsets in `word` where a word starts, but for its own start. Empty when the phrase is not known
    func offsets(word: String, ruby: String) -> [Int] {
        self.table["\(word)\t\(ruby)"] ?? []
    }
}
