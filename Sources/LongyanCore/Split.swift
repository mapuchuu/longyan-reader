import Foundation

/// One split of a stretch of a passage (`Segmenter.split`), and everything that is read off it:
/// a phrase card's rows, a selection widened to whole words, the word a character is part of.
package struct Split: Sendable {
    /// One piece of the split, before pieces that make a longer word are merged into a unit.
    package struct Piece: Sendable {
        package let range: Range<Int>      // character offsets into the passage
        package let kind: Kind
        package let by: Rule               // the layer that made this piece
    }

    /// What a piece is made of, read from its characters alone.
    package enum Kind: Sendable {
        case word      // two or more characters with Chinese among them
        case single    // one Chinese character
        case number    // digits only
        case latin     // letters only, none of them Chinese
        case other
    }

    /// The layer or repair a piece came from (Segmenter.swift, "The split").
    package enum Rule: String, Sendable, Codable {
        case tokenizer     // the platform tokenizer's own word
        case dictionary    // a token the dictionary lacks, or text the tokenizer left out, split by longest match
        case resplit       // A|BC|D → A|BCD
        case adverb        // 真心|疼 → 真|心疼
        case rejoin        // two lone characters that make a word
        case number        // a number cut from the time word it ran into: 十分|钟 → 十|分钟
        case mixed         // letters and digits that touch, or a word with them in it: 3D, U盘
        case frame         // the 中 that closes 从…中: 从失败|中学|到 → 从失败|中|学到
    }

    package let passage: [Character]
    package let window: Range<Int>         // the part of the passage that was split
    package let pieces: [Piece]            // in order, no overlaps; what the tokenizer skipped (spaces, punctuation) is in none
    package let units: [Range<Int>]        // pieces after the 3+ merge: what a phrase card lists

    /// The rows of a phrase card for `range`: the units inside it that have Chinese in them, and
    /// the Latin words the rules name (PUA). Other tokens with no Chinese get no row: the card
    /// has nothing to say about iPhone or 500, and the dictionary's entries for most letters and
    /// numbers are slang that would be wrong beside them (A "to steal", word "my", 88 "bye-bye").
    package func rows(in range: Range<Int>) -> [PhraseToken] {
        let latin = SplitterRules.shared.latinWords
        return units.filter { range.lowerBound <= $0.lowerBound && $0.upperBound <= range.upperBound }
            .enumerated()
            .filter { _, r in r.contains(where: { isCJK(passage[$0]) }) || (!latin.isEmpty && latin.contains(String(passage[r]))) }
            .map { n, r in PhraseToken(id: n, text: String(passage[r]), range: r) }
    }

    /// What a click on the character at `index` opens. It reads the split and has no rules of
    /// its own: the piece under the character, or the whole unit when that is an idiom (a merged
    /// word of four or more characters) or when the piece is a lone character of a merged word
    /// (打 in 打工人). So a click opens a row of the phrase card or a named part of one (老实 in
    /// 老实说). Nil when the split left the character out, or its piece has no Chinese in it:
    /// the U of U盘 opens U盘, a letter of iPhone opens nothing.
    package func target(at index: Int) -> Range<Int>? {
        guard passage.indices.contains(index), let piece = pieces.first(where: { $0.range.contains(index) })?.range,
              piece.contains(where: { isCJK(passage[$0]) }) else { return nil }
        if let unit = units.first(where: { $0.contains(index) }), unit.count >= 4 || (piece.count == 1 && unit.count >= 3) { return unit }
        return piece
    }

    /// `range` widened to the whole of a word it cuts in half. An edge stays put when the stretch
    /// would take in a grammar character, or move more than `maxStretch` characters.
    package func snap(_ range: Range<Int>, maxStretch: Int = 3) -> Range<Int> {
        guard range.count >= 2 else { return range }
        func takesIn(_ r: Range<Int>) -> Bool { !r.contains { Self.stretchStops.contains(passage[$0]) } }

        var start = range.lowerBound, end = range.upperBound
        for r in words {
            if r.lowerBound < start, start < r.upperBound, start - r.lowerBound <= maxStretch,
               takesIn(r.lowerBound..<start) {
                start = r.lowerBound
            }
            if r.lowerBound < end, end < r.upperBound, r.upperBound - end <= maxStretch,
               takesIn(end..<r.upperBound) {
                end = r.upperBound
            }
        }
        return start..<end
    }

    /// The longer word the single character `range` belongs to; nil when it stands on its own,
    /// or when the word is one the tokenizer glued onto 把 or 被.
    package func enclosing(_ range: Range<Int>) -> Range<Int>? {
        guard range.count == 1, let unit = units.first(where: { $0.contains(range.lowerBound) }),
              unit.count > 1, unit.contains(where: { isCJK(passage[$0]) }),
              !unit.contains(where: { $0 != range.lowerBound && "把被".contains(passage[$0]) }) else { return nil }
        return unit
    }

    /// The units that are dictionary words of two or more characters. Every unit of that length
    /// with Chinese in it is one: the split only makes such a piece out of a dictionary word.
    private var words: [Range<Int>] {
        units.filter { r in r.count >= 2 && r.contains(where: { isCJK(passage[$0]) }) }
    }

    /// Grammar characters a stretch never takes in: the tokenizer glues them onto neighbours
    /// (把门, 这时, 就是, 好的) where the reader meant the word beside them.
    private static let stretchStops: Set<Character> = Set("把被就这那在是的了着过地得和跟给对向从也都还又才不吗呢吧啊" + "這過給對從還嗎")

    static func kind(of range: Range<Int>, in passage: [Character]) -> Kind {
        if range.contains(where: { isCJK(passage[$0]) }) { return range.count == 1 ? .single : .word }
        if range.allSatisfy({ passage[$0].isNumber }) { return .number }
        if range.allSatisfy({ passage[$0].isLetter }) { return .latin }
        return .other
    }
}
