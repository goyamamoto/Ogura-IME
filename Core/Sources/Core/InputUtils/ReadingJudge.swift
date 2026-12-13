import Foundation

/// A model trained to tell the reading of typed keys the user meant from the other readings of the same keys (Japanese
/// in kana, Latin words as typed: tokenをおくって against とけんをおくって, みねにのぼる against mineにのぼる), for the
/// naturalness checks of Latin words (see `SegmentsManager.keepingNaturalJapanese`). Unlike Zenzai, which scores how
/// likely a reading is as Japanese input, it has learned which Latin words people write as letters in Japanese
public protocol ReadingJudge: AnyObject {
    /// A score for each of `readings`, in natural log: a higher score, a likelier reading. Nil when it cannot score them
    func scores(of readings: [String]) -> [Float]?
    /// A score for each of `readings` by the judge's capital head, in natural log: trained on a capital on its own
    /// before a noun against a name typed from that capital, both ways (A型 against Agata in 血液型はAgataです, Itoさん
    /// against I都さん), with names and labels in sentences read for their meaning. The checks use it for the readings
    /// they compare because of it (see `ScriptSegmentation.ShorterWord.capitalAloneUnlikely` and
    /// `ScriptSegmentation.LongerWord.capitalReadOn`), and for a capital on its own that the comparison by `scores`
    /// leaves as the word (see `ScriptSegmentation.ShorterWord.capitalAlone`). A capital on its own that `scores`
    /// chooses stays, and so does every other comparison. Nil when the judge has no such head or cannot score them
    func capitalScores(of readings: [String]) -> [Float]?
    /// Whether `wholeScores` can be asked now: the judge has the model for it, loaded
    var judgesWholeReadings: Bool { get }
    /// A score for each of `readings` by the judge's model taught for choosing among whole readings of the same keys (see
    /// `SegmentsManager.readingClearlyBetter`), in natural log: a higher score, a likelier reading. A model apart from the
    /// one that gives `scores`, which stays as it is: the margins of the checks were set with `scores`. Nil when the judge
    /// has no such model or cannot score them
    func wholeScores(of readings: [String]) -> [Float]?
}

public extension ReadingJudge {
    func capitalScores(of readings: [String]) -> [Float]? {
        nil
    }

    var judgesWholeReadings: Bool {
        false
    }

    func wholeScores(of readings: [String]) -> [Float]? {
        nil
    }
}
