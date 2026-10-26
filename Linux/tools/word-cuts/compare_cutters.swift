// How the dictionary's phrase entries are cut into words by macOS's tagger (what Ogura uses on the Mac) and by ICU's
// word breaks for Japanese (a candidate for Linux), as SegmentsManager.splitting sees the cuts: the words from the first
// one not in kana to the last one stay together.
//     swift compare_cutters.swift phrases.tsv > cuts.tsv     (word, reading, value, macOS's cuts, ICU's cuts)
import Foundation
import NaturalLanguage

typealias Open = @convention(c) (Int32, UnsafePointer<CChar>, UnsafePointer<UInt16>, Int32, UnsafeMutablePointer<Int32>) -> OpaquePointer?
typealias Next = @convention(c) (OpaquePointer) -> Int32
typealias Close = @convention(c) (OpaquePointer) -> Void
let icu = dlopen("/usr/lib/libicucore.dylib", RTLD_NOW)!
let ubrkOpen = unsafeBitCast(dlsym(icu, "ubrk_open")!, to: Open.self)
let ubrkNext = unsafeBitCast(dlsym(icu, "ubrk_next")!, to: Next.self)
let ubrkClose = unsafeBitCast(dlsym(icu, "ubrk_close")!, to: Close.self)

func icuCuts(_ text: String) -> [Int] {
    let units = Array(text.utf16)
    var status: Int32 = 0
    guard let breaker = ubrkOpen(1, "ja", units, Int32(units.count), &status), status <= 0 else { return [] }
    defer { ubrkClose(breaker) }
    var cuts: [Int] = []
    while true {
        let end = ubrkNext(breaker)
        if end < 0 || Int(end) >= units.count { break }
        cuts.append(text.distance(from: text.startIndex, to: String.Index(utf16Offset: Int(end), in: text)))
    }
    return cuts
}

func taggerCuts(_ text: String) -> [Int] {
    let tagger = NLTagger(tagSchemes: [.tokenType])
    tagger.string = text
    tagger.setLanguage(.japanese, range: text.startIndex ..< text.endIndex)
    var cuts: [Int] = []
    tagger.enumerateTags(in: text.startIndex ..< text.endIndex, unit: .word, scheme: .tokenType, options: []) { _, range in
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        if offset > 0 { cuts.append(offset) }
        return true
    }
    return cuts
}

func isKana(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { (0x3041 ... 0x309F).contains($0.value) || (0x30A0 ... 0x30FF).contains($0.value) }
}

/// The cuts left after SegmentsManager.splitting joins the words from the first one not in kana to the last
func joined(_ cuts: [Int], of text: String) -> [Int] {
    let characters = Array(text)
    let bounds = [0] + cuts + [characters.count]
    let surfaces = zip(bounds, bounds.dropFirst()).map { String(characters[$0 ..< $1]) }
    guard let first = surfaces.firstIndex(where: { !isKana($0) }), let last = surfaces.lastIndex(where: { !isKana($0) }), first < last else {
        return cuts
    }
    return cuts.enumerated().filter { !(first ..< last).contains($0.offset) }.map(\.element)
}

for line in try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n") {
    let fields = line.split(separator: "\t").map(String.init)
    let word = fields[0]
    let mac = joined(taggerCuts(word), of: word), linux = joined(icuCuts(word), of: word)
    print([word, fields[1], fields[4], mac.map(String.init).joined(separator: ","), linux.map(String.init).joined(separator: ",")].joined(separator: "\t"))
}
