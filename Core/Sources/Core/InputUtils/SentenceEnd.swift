/// Where a sentence ends. Everything that asks it uses this one answer: the thorough conversion asked for with no wait
/// once a sentence is done (`InputSession.thoroughConversionDelay(afterTyping:)`), the start of a long input committed
/// at a sentence done (`SegmentsManager.longInputHead`), and the sentences of a context (`ContinuationPrompt.sentences`).
///
/// A sentence ends with a sentence-ending mark, in full width, half width or half-width kana alike: the keys put one or
/// the other into the reading by the settings (。 or ． by Config.PunctuationStyle, ？！ or ?! by
/// Config.TypeHalfWidthSymbols). The closing brackets and quotation marks after the mark belong to the sentence they
/// close (「…です。」). The Latin period ends a sentence only where the text ends or whitespace or a closing bracket
/// follows it, so that "e.g." and "3.5" are not ends
public enum SentenceEnd {
    /// The marks that end a sentence wherever they stand
    public static let marks: Set<Character> = ["。", "．", "｡", "！", "!", "？", "?"]
    /// The Latin period (see the type's description)
    public static let latinPeriod: Character = "."
    /// Every mark that can end a sentence: `marks` and the Latin period. For lists of punctuation; whether one of them
    /// ends a sentence at a given place is `ends(_:before:)`
    public static let allMarks: Set<Character> = marks.union([latinPeriod])
    /// The closing brackets and quotation marks, which belong to the sentence they close
    public static let closers: Set<Character> = ["」", "』", "）", ")", "】", "］", "]", "〉", "》", "”", "’"]

    /// Whether `character` ends a sentence when `next` follows it (nil: the text ends there)
    public static func ends(_ character: Character, before next: Character?) -> Bool {
        if Self.marks.contains(character) {
            return true
        }
        guard character == Self.latinPeriod else {
            return false
        }
        guard let next else {
            return true
        }
        return next.isWhitespace || next.isNewline || Self.closers.contains(next)
    }

    /// Whether a sentence is done where `text` ends: its last character is a sentence-ending mark, the closing brackets
    /// after the mark counted with the sentence. `next` is what follows `text` (nil: nothing does)
    public static func isDone(_ text: some StringProtocol, before next: Character? = nil) -> Bool {
        var following = next
        for character in text.reversed() {
            if Self.closers.contains(character) {
                following = character
                continue
            }
            return Self.ends(character, before: following)
        }
        return false
    }
}
