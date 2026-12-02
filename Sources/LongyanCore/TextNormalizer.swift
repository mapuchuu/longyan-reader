import Foundation

/// Which cleaning rules changed the text.
package struct Cleaned: OptionSet, Sendable, Codable, Equatable {
    package let rawValue: Int
    package init(rawValue: Int) { self.rawValue = rawValue }
    package static let unwrapped = Cleaned(rawValue: 1 << 1)
    package static let trimmed = Cleaned(rawValue: 1 << 5)
}

/// Text as the cards read it: the passage with what an app or a page layout put into it taken
/// out, and the selection moved onto the same characters.
package struct CleanText: Sendable {
    package let passage: [Character]
    /// The selection in `passage`. Empty stays empty: the pointed character's new index.
    package let range: Range<Int>
    package let cleaned: Cleaned
    /// For each character kept, its index in the text as read.
    package let source: [Int]
}

/// The one place text is cleaned before anything looks at its characters. `LookupPlan` is its
/// only caller, so no way of opening a card can skip it.
package enum TextNormalizer {
    /// A character that was kept, and where it was in the text as read.
    typealias Kept = (c: Character, at: Int)

    /// The rules run in order, each over what the one before kept. None of them tracks the
    /// selection: every kept character carries its index in the text as read, and the range is
    /// mapped once at the end (`map`).
    package static func normalize(_ passage: [Character], range: Range<Int>, origin: ReadOrigin.Source) -> CleanText {
        var text: [Kept] = passage.enumerated().map { ($0.element, $0.offset) }
        var cleaned: Cleaned = []
        func run(_ rule: Cleaned, _ pass: ([Kept]) -> [Kept]) {
            let out = pass(text)
            if out.count != text.count { cleaned.insert(rule) }
            text = out
        }
        run(.unwrapped, unwrap)
        let kept = text.map(\.c), source = text.map(\.at)
        let mapped = map(range, source: source)
        let trimmed = trim(mapped, in: kept)
        if trimmed != mapped { cleaned.insert(.trimmed) }
        return CleanText(passage: kept, range: trimmed, cleaned: cleaned, source: source)
    }

    /// A bound moves to the first kept character at or after it in the text as read, or to the
    /// end. The same for a selection's two ends and for a pointed character.
    static func map(_ range: Range<Int>, source: [Int]) -> Range<Int> {
        func index(_ bound: Int) -> Int {
            var lo = 0, hi = source.count
            while lo < hi { let m = (lo + hi) / 2; if source[m] < bound { lo = m + 1 } else { hi = m } }
            return lo
        }
        let lo = index(range.lowerBound)
        return lo..<max(lo, index(range.upperBound))
    }

    /// Text in PDFs and narrow columns wraps mid-word (跟着师⏎父), which splits words and makes
    /// translators treat each line as its own sentence. Removes single line breaks next to
    /// Chinese text, and the spaces around them; a blank line is a real break and stays.
    static func unwrap(_ text: [Kept]) -> [Kept] {
        guard text.contains(where: { $0.c.isNewline }) else { return text }
        var out: [Kept] = []
        out.reserveCapacity(text.count)
        var i = 0
        while i < text.count {
            guard text[i].c.isNewline else { out.append(text[i]); i += 1; continue }
            // The whole run of whitespace around this line break.
            var end = i
            var breaks = 0
            while end < text.count, text[end].c.isWhitespace {
                if text[end].c.isNewline { breaks += 1 }
                end += 1
            }
            var kept = out.count
            while kept > 0, out[kept - 1].c.isWhitespace { kept -= 1 }
            let prev = kept > 0 ? out[kept - 1].c : nil, next = end < text.count ? text[end].c : nil
            if breaks == 1, let prev, let next, !prev.isASCII || !next.isASCII {
                out.removeSubrange(kept...)
            } else {
                out.append(contentsOf: text[i..<end])
            }
            i = end
        }
        return out
    }

    /// The range moved in past surrounding whitespace and punctuation, so "，研究生。" looks up
    /// 研究生. Nothing is deleted: the passage keeps its punctuation.
    static func trim(_ range: Range<Int>, in passage: [Character]) -> Range<Int> {
        var lo = range.lowerBound, hi = range.upperBound
        // Digits stay: 2023年 or 100元 is what was meant.
        func keep(_ c: Character) -> Bool { isCJK(c) || c.isLetter || c.isNumber }
        while lo < hi, !keep(passage[lo]) { lo += 1 }
        while hi > lo, !keep(passage[hi - 1]) { hi -= 1 }
        return lo..<hi
    }
}
