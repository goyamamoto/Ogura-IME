@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// The known words typed with a capital that the choice among whole readings counts (see
// `SegmentsManager.KnownCapitalWords`): a single letter, capitals only, the word list and the capital place names, and
// Japanese proper nouns in romaji (`SegmentsManager.readsAsJapaneseProperNoun`): the letters are read as standard romaji
// in every way they can be, and the dictionary is asked for each reading. The convention: a Japanese proper noun may be
// written in romaji with a capital (Kanagawa県); no other Japanese word typed with a capital counts as a word.

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let supplement = repository.appendingPathComponent("Ogura/Resources/Dictionary/supplement", isDirectory: true)

@Test("ローマ字の読み（標準の綴りだけ）: 書き方の違うローマ字（shi/si、chi/ti、ju/zyu）は同じかなになり、促音は重ねた子音、n はどこでも ん と読める。標準でない綴り（co、jyu）では読まない")
func lettersReadAsStandardRomaji() {
    func readings(_ word: String) -> [String] {
        SegmentsManager.KnownCapitalWords.kanaReadings(of: word)
    }
    #expect(readings("itayanagi").contains("いたやなぎ"))
    #expect(readings("sinzyuku").contains("しんじゅく"))
    #expect(readings("shinjuku").contains("しんじゅく"))
    #expect(readings("kiriguti").contains("きりぐち"))
    #expect(readings("kiriguchi").contains("きりぐち"))
    #expect(readings("innoshima").contains("いんのしま"))
    #expect(readings("shinichi").contains("しんいち"))
    #expect(readings("hokkaido").contains("ほっかいど"))
    // Hepburn writes づ and ぢ as zu and ji
    #expect(readings("iizuka").contains("いいづか"))
    #expect(readings("iizuka").contains("いいずか"))
    // Capitals are read as their letters
    #expect(readings("Itayanagi").contains("いたやなぎ"))
    // jyu is an input method's spelling, not a standard one
    #expect(!readings("shinjyuku").contains("しんじゅく"))
    // co is read by the input table only
    #expect(readings("coregawa").isEmpty)
    #expect(readings("x").isEmpty)
    #expect(readings("").isEmpty)
}

@MainActor
@Test("辞書の固有名詞: 標準のローマ字で読んだかなが、辞書に漢字で書く固有名詞（人名・地名など）としてあるときだけ固有名詞とする。普通の語（Kyou = 今日）は数えない")
func properNounsAreAskedOfTheDictionary() {
    let manager = managerWithSupplement()
    // Kyou: 京 is a family name, a given name and a place. Iizuka, Uozu: Hepburn's zu for づ. Megurogawa, Ebino: 目黒川
    // and 海老野 are in the supplementary dictionary only
    for word in ["Ogawa", "Agata", "Itayanagi", "Kanagawa", "Kyou", "Iizuka", "Uozu", "Megurogawa", "Ebino"] {
        #expect(manager.readsAsJapaneseProperNoun(word), "\(word)")
    }
    for word in ["Wingawa", "Gogawa", "Nodegawa", "Meltano"] {
        #expect(!manager.readsAsJapaneseProperNoun(word), "\(word)")
    }
    // Without the supplementary dictionary the bundled one alone is asked
    let alone = SegmentsManager(
        kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
        applicationDirectoryURL: freshTestLearningDirectory(),
        personalizationDirectoryURL: nil,
        context: .init(useZenzai: false, resourcesDirectoryURL: freshTestLearningDirectory())
    )
    #expect(alone.readsAsJapaneseProperNoun("Kanagawa"))
    #expect(!alone.readsAsJapaneseProperNoun("Megurogawa"))
    // The answer kept is the answer asked
    #expect(manager.readsAsJapaneseProperNoun("ogawa"))
}

/// A manager with the bundled dictionary and the supplementary one, no model
@MainActor
private func managerWithSupplement() -> SegmentsManager {
    SegmentsManager(
        kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
        applicationDirectoryURL: freshTestLearningDirectory(),
        personalizationDirectoryURL: nil,
        context: .init(useZenzai: false, supplementaryDictionaryURL: supplement)
    )
}

@MainActor
@Test("大文字で打った知っている語: 1 文字、大文字だけ、単語の一覧（Win、Go、Main）、大文字の地名（Florida）、ローマ字の日本の固有名詞（Ogawa、Kanagawa）、中の大文字で分けた部分がどれも知っている語（eMMC、MacWrite、KENishikawa）。Wingawa、Gogawa、Meltano は知らない")
func knownCapitalWordsAreCounted() throws {
    let lexicon = try ScriptLexicon(contentsOf: repository.appendingPathComponent("Ogura/Resources/ScriptModel/lexicon.tsv"))
    let manager = managerWithSupplement()
    func known(_ word: String) -> Bool {
        SegmentsManager.KnownCapitalWords.isKnown(word, lexicon: lexicon, readsAsProperNoun: manager.readsAsJapaneseProperNoun)
    }
    // One letter; capitals only
    for word in ["A", "O", "MMC", "KEN"] {
        #expect(known(word), "\(word)")
    }
    // The word list (Win, Go, Main, Mac, Tokyo), the capital place names (Florida, Mogadishu)
    for word in ["Win", "Go", "Main", "Mac", "Tokyo", "Florida", "Mogadishu"] {
        #expect(known(word), "\(word)")
    }
    // Japanese proper nouns in romaji; Gokei too: the dictionary has 呉景 and 呉慶, names, for ごけい
    for word in ["Ogawa", "Itayanagi", "Kanagawa", "Gokei"] {
        #expect(known(word), "\(word)")
    }
    // Inner capitals: e and MMC, Mac and Write, KEN and Ishikawa
    for word in ["eMMC", "MacWrite", "KENishikawa"] {
        #expect(known(word), "\(word)")
    }
    // Neither a word of the lists nor a Japanese proper noun
    for word in ["Wingawa", "Gogawa", "Meltano"] {
        #expect(!known(word), "\(word)")
    }
}

@MainActor
@Test("読みの中で数える語: 大文字を含む英字だけの語のうち知っている語。Win＋がわ は 1、Wingawa は 0、小文字の win と数字を含む語は数えない")
func knownCapitalWordsOfAReading() throws {
    let lexicon = try ScriptLexicon(contentsOf: repository.appendingPathComponent("Ogura/Resources/ScriptModel/lexicon.tsv"))
    let manager = managerWithSupplement()
    func count(_ keys: String, _ ranges: [Range<Int>]) -> Int {
        let keys = Array(keys)
        let words = ranges.map { LatinInputGuess.Span(word: String(keys[$0]), keys: $0) }
        return SegmentsManager.KnownCapitalWords.knownWords(of: words, keys: keys, lexicon: lexicon, readsAsProperNoun: manager.readsAsJapaneseProperNoun)
    }
    #expect(count("Wingawaniarimasu", [0 ..< 3]) == 1)
    #expect(count("Wingawaniarimasu", [0 ..< 7]) == 0)
    #expect(count("winngawaniarimasu", [0 ..< 3]) == 0)
    #expect(count("GotoRustwohikaku", [0 ..< 2, 4 ..< 8]) == 2)
    #expect(count("Win11gawa", [0 ..< 5]) == 0)
    #expect(count("Ogawasannnikikimasu", []) == 0)
}

@MainActor
@Test("一般的な語で英字を終える読み: ほかの読みに同じキーから始まる、より長い知らない語があるときだけ数える。Go＋がわ（Gogawa に対して）は 1、G・Gog・Gogawa・Gogawano は 0。gog・node・kana と機能語の no は一般的な語ではない")
func commonWordEndsOfReadings() throws {
    let lexicon = try ScriptLexicon(contentsOf: repository.appendingPathComponent("Ogura/Resources/ScriptModel/lexicon.tsv"))
    let manager = managerWithSupplement()
    // What the lists say: go, win and main are common words; gog, node, kana and the function word no are entries of
    // the word list only
    for word in ["go", "win", "main"] {
        #expect(lexicon.hasEntry(word) && lexicon.isCommon(word), "\(word)")
    }
    for word in ["gog", "node", "kana", "no"] {
        #expect(lexicon.hasEntry(word) && !lexicon.isCommon(word), "\(word)")
    }
    // Each reading as its words' keys (the readings compared); the count of each, against the longest unknown words of
    // those readings
    func counts(_ keys: String, _ readings: [[Range<Int>]]) -> [Int] {
        let keys = Array(keys)
        let spans = readings.map { $0.map { LatinInputGuess.Span(word: String(keys[$0]), keys: $0) } }
        let longest = SegmentsManager.KnownCapitalWords.longestUnknownWords(of: spans, keys: keys, lexicon: lexicon, readsAsProperNoun: manager.readsAsJapaneseProperNoun)
        return spans.map { SegmentsManager.KnownCapitalWords.commonWordEnds(of: $0, keys: keys, longestUnknown: longest, lexicon: lexicon) }
    }
    // Gogawa, Go, G, Gog, Gogawano; and Go with a word of its own where Gogawa goes on (ga): those keys are not kana there
    #expect(counts("Gogawanomonndai", [[0 ..< 6], [0 ..< 2], [0 ..< 1], [0 ..< 3], [0 ..< 8], [0 ..< 2, 2 ..< 4]]) == [0, 1, 0, 0, 0, 0])
    // Against the unknown Nodeban: neither Node nor the function word No is a common word
    #expect(counts("Nodebanndesu", [[0 ..< 7], [0 ..< 4], [0 ..< 2]]) == [0, 0, 0])
    // Kanagawa is known (a Japanese proper noun), and kana is no common word
    #expect(counts("Kanagawakenn", [[0 ..< 8], [0 ..< 4]]) == [0, 0])
    // One letter against the unknown Ikea
    #expect(counts("Ikeadekagu", [[0 ..< 4], [0 ..< 1]]) == [0, 0])
    // A common word with no longer unknown word among the readings
    #expect(counts("Gonokotoba", [[0 ..< 2], [0 ..< 1]]) == [0, 0])
    // Only once a longer one is among the readings: Wingawa
    #expect(counts("Wingawaniarimasu", [[0 ..< 7], [0 ..< 3]]) == [0, 1])
    #expect(counts("Wingawaniarimasu", [[0 ..< 3]]) == [0])
}
