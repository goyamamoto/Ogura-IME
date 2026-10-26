#if canImport(ContinuationMLX)
import ContinuationMLX
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

// A capital on its own before a Japanese word (A面, O型). Consonant capitals stand alone for the identification model
// (B面, Tシャツ); a vowel starts names too, so the model may read the keys after it on as one Latin word (Amenn for
// Amennni). The naturalness checks compare a capital alone as a shorter word as well (see
// `TaggerScriptIdentifier.shorterWords`), unless the word read on is one the lexicon knows: a known place name is not
// cut into its capital and kana (Dhaka, not D墓). A known word is compared too when what follows it would start with ん,
// as no Japanese word does (Amen|ndeha: A面では).

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let scriptModel = repository.appendingPathComponent("Ogura/Resources/ScriptModel", isDirectory: true)
private let models = EvaluationModels(repository: repository, environment: [:])
/// The bundled reading judge of the naturalness checks, where the tree has it
private let readingJudge = try? CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))
private let hasModels = models.hasZenzai && readingJudge != nil

/// The finished input of `keys`, typed as romaji
private func typed(_ keys: String) throws -> TypedInput {
    var text = ComposingText()
    for key in keys {
        text.insertAtCursorPosition([.init(piece: .key(intention: KeyMap.h2zMap(key), input: key, modifiers: key.isUppercase ? [.shift] : []), inputStyle: .mapped(id: .defaultRomanToKana))])
    }
    return try #require(TypedInput(text, finished: true))
}

/// The shorter words the identification layer offers the checks for the finished input of `keys`
private func shorterWords(_ keys: String) throws -> [String] {
    let identifier = try TaggerScriptIdentifier(modelDirectory: scriptModel, converter: KanaKanjiConverter.withDefaultDictionary(), naturalnessChecked: true)
    return try identifier.segment(typed(keys)).shorterWords.map(\.shorter.word)
}

@Test("大文字一文字も短い語として比べる: Amenn の A は比べ、辞書にある地名 Dhaka の D は比べない")
func aCapitalAloneIsComparedUnlessTheWordIsKnown() throws {
    #expect(try shorterWords("Amennnikakunodesu.").contains("A"))
    #expect(try !shorterWords("Dhakakarakimashita.").contains("D"))
}

@Test("語のあとが「ん」で始まるか: 子音の前の n と nn は「ん」、母音の前の n や最後の n は違う")
func whatFollowsAWordStartsWithSyllabicN() throws {
    #expect(try typed("Amenndeha").startsWithSyllabicN(from: 4))
    #expect(try typed("Amennnde").startsWithSyllabicN(from: 3))
    #expect(try !typed("Amennide").startsWithSyllabicN(from: 4))
    #expect(try !typed("Amendeha").startsWithSyllabicN(from: 4))
    #expect(try !typed("Amen").startsWithSyllabicN(from: 3))
}

@Test("辞書にある語でも、続きが「ん」で始まるなら大文字一文字を比べる: Amen|ndeha の A は比べ、Amen|to の A は比べない")
func aCapitalAloneIsComparedWhenWhatFollowsAKnownWordStartsWithSyllabicN() throws {
    #expect(try shorterWords("Amenndehadamedesuka.").contains("A"))
    #expect(try !shorterWords("Amentoiimashita.").contains("A"))
}

// The capital head is a model file of its own beside the judge's (capital.mlmodelc). A judge that loaded without it would
// give no capital scores, and the checks would silently stop comparing a capital alone by the sentence
@Test("同梱の判定機は、読みの判定と大文字の判定の両方を返す: 大文字の判定は血液型のあとを A型 と読む")
func theBundledJudgeGivesBothScores() throws {
    let judge = try CoreMLReadingJudge(directory: repository.appendingPathComponent("Ogura/Resources/ReadingJudge", isDirectory: true))
    let readings = ["AgataさんのけつえきがたはAがたです。", "AgataさんのけつえきがたはAgataです。"]
    #expect(judge.scores(of: readings)?.count == 2)
    let capital = try #require(judge.capitalScores(of: readings))
    #expect(capital.count == 2 && capital[0] > capital[1])
}

/// What typing `keys`, a pause and Enter commit: live conversion with Zenzai, the bundled identification model and the
/// bundled reading judge
@MainActor
private func committed(_ keys: String) -> String {
    final class Host: InputSessionHost {
        var inserted: [String] = []
        func insertText(_ text: String) { self.inserted.append(text) }
        func updateMarkedText(_ markedText: SegmentsManager.MarkedText) {}
        func switchInputMode(_ language: InputLanguage) {}
        func candidateRow(forNumberKey number: Int) -> Int { number - 1 }
        func leftSideContext(maxCount: Int) -> String? { "" }
        func rightSideContext(maxCount: Int) -> String? { nil }
    }
    let pauses = TypingPauses()
    let manager = SegmentsManager(
        kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
        applicationDirectoryURL: freshTestLearningDirectory(),
        personalizationDirectoryURL: nil,
        context: .init(
            useZenzai: true,
            resourcesDirectoryURL: models.resourcesDirectoryURL,
            liveConversionEnabled: true,
            learnedScriptIdentification: true,
            scriptModelDirectoryURL: scriptModel,
            zenzaiWeightURL: models.zenzaiWeightURL,
            supplementaryDictionaryURL: models.supplementaryDictionaryURL,
            readingJudge: readingJudge
        )
    )
    let session = InputSession(segmentsManager: manager, settingsProvider: {
        InputSession.Settings(liveConversionEnabled: true, keyBindingStyle: .msIME, inputStyle: .mapped(id: .defaultRomanToKana), typeHalfWidthSymbols: true)
    }, typingPauseScheduler: pauses.scheduler)
    let host = Host()
    session.host = host
    for character in keys {
        let text = String(character)
        _ = session.handle(KeyEventCore(modifierFlags: character.isUppercase ? [.shift] : [], characters: text, charactersIgnoringModifiers: text.lowercased(), keyCode: 0))
    }
    pauses.pause()
    _ = session.handle(KeyEventCore(modifierFlags: [], characters: "\r", charactersIgnoringModifiers: "\r", keyCode: 0x24))
    return host.inserted.joined()
}

/// A vowel capital alone before a Japanese word, at the start of the input
private let capitalAlone: [(keys: String, committed: String)] = [
    ("Amennnikakunodesu.", "A面に書くのです。"),
    ("Amennhakakimasenn.", "A面は書きません。"),
    ("chichihaOgatadesu.", "父はO型です。")
]

@MainActor
@Test("大文字一文字のあとの日本語の語: 母音の大文字も一文字で終わる（A面に、O型）", .enabled(if: hasModels), arguments: capitalAlone.indices)
func aVowelCapitalAloneEndsBeforeAJapaneseWord(row: Int) {
    let sentence = capitalAlone[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// A vowel capital alone where the letters read on are a word the lexicon knows (Amen, Agu) and what follows it would
/// start with ん
private let beforeSyllabicN: [(keys: String, committed: String)] = [
    ("Amenndeonegaishimasu.", "A面でお願いします。"),
    ("AmenndehanakuBmennnikaitekudasai.", "A面ではなくB面に書いてください。"),
    ("Amenndakeinsatsushimasu.", "A面だけ印刷します。"),
    ("AgunntoBgunnwohikakushimasu.", "A群とB群を比較します。")
]

@MainActor
@Test("辞書にある語に読める続きのあとが「ん」: 大文字一文字で終わる（A面で、A群と）", .enabled(if: hasModels), arguments: beforeSyllabicN.indices)
func aCapitalAloneEndsBeforeAKnownWordFollowedBySyllabicN(row: Int) {
    let sentence = beforeSyllabicN[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// Capitals that stood alone before, and names that start with a capital and go on in letters that read as kana
private let staysAsItIs: [(keys: String, committed: String)] = [
    ("Bmennnikakunodesu.", "B面に書くのです。"),
    ("Tshatsuwokimasu.", "Tシャツを着ます。"),
    ("Dhakakarakimashita.", "Dhakaから来ました。"),
    ("Zhoukouniryokouniikimasu.", "Zhoukouに旅行に行きます。"),
    ("Osakanisunndeimasu.", "Osakaに住んでいます。"),
    ("Amazonnichuumonnshimashita.", "Amazonに注文しました。"),
    ("Amazonndesu.", "Amazonんです。"),
    ("Amentoiimashita.", "Amenと言いました。"),
    ("Londonnisunndeimasu.", "Londonに住んでいます。"),
    ("Alansanndesu.", "Alanさんです。")
]

@MainActor
@Test("大文字から打った名前と、前から一文字だった大文字はそのまま（Dhaka、Osaka、B面、Tシャツ）", .enabled(if: hasModels), arguments: staysAsItIs.indices)
func namesAndConsonantCapitalsStayAsTheyWere(row: Int) {
    let sentence = staysAsItIs[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// A capital alone before a noun the letters read on would spell out (Arann, Aann, Asha). The capital alone is offered
/// as a shorter word and the naturalness checks decide: the reading judge scores the reading with the capital alone
/// (Aらんを…) against the reading in letters (Arannを…).
private let decidedByTheReadingJudge: [(keys: String, committed: String)] = [
    ("Arannhakuurannnishimasu.", "A欄は空欄にします。"),
    ("Arannwomitekudasai.", "A欄を見てください。"),
    ("konoArannwoumetekudasai.", "このA欄を埋めてください。"),
    ("Aannwosaiyoushimasu.", "A案を採用します。"),
    ("Ashanomitsumoriwomimashita.", "A社の見積もりを見ました。"),
    ("Asouwota-gettonishimasu.", "A層をターゲットにします。"),
    ("Bannmokenntoushimashou.", "B案も検討しましょう。")
]

@MainActor
@Test("大文字一文字のあとの名詞を読みの判定機が選ぶ（A欄、A案、A社、A層、B案）", .enabled(if: hasModels), arguments: decidedByTheReadingJudge.indices)
func theReadingJudgePrefersACapitalAloneBeforeANoun(row: Int) {
    let sentence = decidedByTheReadingJudge[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// What the reading judge must leave alone while it prefers a capital alone before a noun: names whose letters after
/// the capital read as kana, and lower-case words that the checks decide by a small difference
private let leftAloneByTheReadingJudge: [(keys: String, committed: String)] = [
    ("Shihezikarakimashita.", "Shiheziから来ました。"),
    ("Changdekarakimashita.", "Changdeから来ました。"),
    ("operadehaarimasenn.", "operaではありません。"),
    ("tokenwohakkousuru", "tokenを発行する"),
    ("namaehaname", "名前はname")
]

@MainActor
@Test("読みの判定機は名前と小文字の語を変えない（Shihezi、Changde、opera、token、name）", .enabled(if: hasModels), arguments: leftAloneByTheReadingJudge.indices)
func theReadingJudgeLeavesNamesAndLowerCaseWordsAlone(row: Int) {
    let sentence = leftAloneByTheReadingJudge[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// A capital on its own or a name typed from that capital, which only the sentence tells apart. The identification model
/// gives the other reading next to nothing, so the checks compare it with the reading judge's capital head (see
/// `ReadingJudge.capitalScores`): the capital alone before a noun (A in Agata: A型), the capital read on as a name (Ito
/// in Itosann: Itoさん). Each row with the commits accepted, separated by |
private let decidedByTheSentence: [(keys: String, committed: String)] = [
    ("ketsuekigatahaAgatadesu.", "血液型はA型です。"),
    ("musumehaAgumidesu.", "娘はA組です。"),
    ("hyounoAgyouwomitekudasai.", "表のA行を見てください。"),
    ("Agawanotannshidesu.", "A側の端子です。"),
    ("Atouniarimasu.", "A棟にあります。|A等にあります。"),
    ("Itosanngatanntoushimasu.", "Itoさんが担当します。"),
    ("kinouItosanntoaimashita.", "昨日Itoさんと会いました。"),
    ("Onosanntohanashimashita.", "Onoさんと話しました。"),
    ("Enyanokyokugasukidesu.", "Enyaの曲が好きです。")
]

@MainActor
@Test("大文字一文字か名前かを文脈で選ぶ（血液型はA型です、A側の端子、Itoさんが担当します）", .enabled(if: hasModels), arguments: decidedByTheSentence.indices)
func aCapitalAloneOrANameIsChosenByTheSentence(row: Int) {
    let sentence = decidedByTheSentence[row]
    let committed = committed(sentence.keys)
    #expect(sentence.committed.split(separator: "|").contains { $0 == committed }, "\(sentence.keys) → \(committed)")
}

/// The same keys where the sentence tells the other way, and comparisons made before that must not change
private let keptByTheSentence: [(keys: String, committed: String)] = [
    ("Agatasanngakimashita.", "Agataさんが来ました。"),
    ("kochirahaAgatasanndesu.", "こちらはAgataさんです。"),
    ("Ogatasenseinojugyoudesu.", "Ogata先生の授業です。"),
    ("tanntouhaOgawasanndesu.", "担当はOgawaさんです。"),
    ("Akikonime-ruwookurimashita.", "Akikoにメールを送りました。"),
    ("watashihaOsakashiniikimasu", "私はOsaka市に行きます"),
    ("kaijouhaEtoudesu.", "会場はE棟です。"),
    ("Bannmokenntoushimashou.", "B案も検討しましょう。")
]

@MainActor
@Test("文脈が名前を示す文と、前から比べていた文はそのまま（Agataさん、Ogata先生、Osaka市、E棟、B案）", .enabled(if: hasModels), arguments: keptByTheSentence.indices)
func namesAndEarlierComparisonsStayByTheSentence(row: Int) {
    let sentence = keptByTheSentence[row]
    #expect(committed(sentence.keys) == sentence.committed, "\(sentence.keys)")
}

/// A capital on its own the identification model does not find unlikely (the O of the second Ogata, after the name
/// Ogata earlier in the sentence): the ordinary comparison keeps the word, so the capital head is asked as well (see
/// `ScriptSegmentation.ShorterWord.capitalAlone`). Each row with the commits accepted, separated by |
private let aNameAndItsLabel: [(keys: String, committed: String)] = [
    ("OgatasannnoketsuekigatahaOgatadesu.", "Ogataさんの血液型はO型です。"),
    ("OgatasannhakennketsudeOgatatowakarimashita.", "Ogataさんは献血でO型とわかりました。|Ogataさんは献血でO型と分かりました。"),
    ("ItousannnoheyahaItouniarimasu.", "Itouさんの部屋はI棟にあります。"),
    ("EgumisannharainennEguminotannninnninarimasu.", "Egumiさんは来年E組の担任になります。"),
    ("AgawasannhaAgawanosekinisuwarimasu.", "AgawaさんはA側の席に座ります。"),
    ("Aonnwodashitekudasai.", "A音を出してください。")
]

@MainActor
@Test("名前とその人の区分が一文にある（Ogataさんの血液型はO型です、Itouさんの部屋はI棟にあります）", .enabled(if: hasModels), arguments: aNameAndItsLabel.indices)
func aNameAndItsLabelInOneSentence(row: Int) {
    let sentence = aNameAndItsLabel[row]
    let committed = committed(sentence.keys)
    #expect(sentence.committed.split(separator: "|").contains { $0 == committed }, "\(sentence.keys) → \(committed)")
}
#endif
