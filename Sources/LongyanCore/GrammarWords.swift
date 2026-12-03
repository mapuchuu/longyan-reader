import Foundation

/// Words that are grammar rather than vocabulary, too common and too hard to label for picking
/// a dictionary sense to help. They get one fixed line, with no model call. So does a surname
/// where the sentence shows it is one (`Names`).
package struct GrammarWord {
    package let reading: String     // the dictionary's pinyin: "de5"
    package let summary: String
    /// A surname here (`Names`): the card shows no note, and lists a few ordinary meanings.
    package var isName = false

    /// The senses worth listing: this reading's, without pronunciation notes. A surname's
    /// reading has no senses (the dictionary's are left out), so its list is the usual preview.
    package func listed(_ senses: [Sense]) -> [Sense] {
        if isName { return senses.preview(chosen: nil, limit: 3).map { senses[$0] } }
        return senses.filter { $0.pinyin == reading && !$0.gloss.hasPrefix("also pr.") }
    }
}

package enum GrammarWords {
    private static let de = GrammarWord(reading: "de5", summary: "'s; of; marks a description")
    private static let le = GrammarWord(reading: "le5", summary: "action done, or a new situation")
    /// 吃不了, 走得了: "liǎo", about whether something can be done.
    private static let liao = GrammarWord(reading: "liao3", summary: "can / can't (after a verb)")

    /// `index` is where the word starts in `passage`; what comes before it can change the reading.
    /// No fixed line for 的 or 了 inside a dictionary word that reads it otherwise (目的 dì, 的确 dí,
    /// 打的 dī, 了解 liǎo, 一目了然): the card takes the ordinary path, with the word's reading
    /// (`readingInWord`), and its header agrees with its "Part of" line.
    package static func entry(_ word: String, in passage: [Character], at index: Int, dict: CEDict? = CEDict.current) -> GrammarWord? {
        guard let fixed = fixedLine(word, in: passage, at: index) else { return Names.surname(word, in: passage, at: index) }
        return otherReading(fixed, word, in: passage, at: index, dict: dict) == nil ? fixed : nil
    }

    /// The reading of 的 or 了 in the dictionary word it sits in here, when that differs from its
    /// fixed line: "di4" for 的 in 目的, "liao3" for 了 in 了解. Nil for any other character, or
    /// when the word reads it the same (为了 le, 受不了 liǎo).
    package static func readingInWord(_ word: String, in passage: [Character], at index: Int, dict: CEDict? = CEDict.current) -> String? {
        fixedLine(word, in: passage, at: index).flatMap { otherReading($0, word, in: passage, at: index, dict: dict) }
    }

    private static func fixedLine(_ word: String, in passage: [Character], at index: Int) -> GrammarWord? {
        switch word {
        case "的": return de
        case "了":
            let before = passage.indices.contains(index - 1) ? passage[index - 1] : nil
            if before == "不" { return liao }
            guard before == "得" else { return le }
            // 走得了 is liǎo, but after a subject 得 is the verb itself: 他得了感冒 is le. (A name
            // as subject, 小王得了奖, still reads liǎo.)
            let subject = passage.indices.contains(index - 2) ? passage[index - 2] : nil
            return subject.map { isCJK($0) && !"我你他她它们們".contains($0) } ?? false ? liao : le
        default: return nil
        }
    }

    /// The word around the character, as the card's "Part of" line finds it (`Segmenter.enclosingWord`),
    /// and the reading its first meaning gives the character, when that isn't the fixed line's.
    private static func otherReading(_ fixed: GrammarWord, _ word: String, in passage: [Character], at index: Int, dict: CEDict?) -> String? {
        guard let dict, word.count == 1, passage.indices.contains(index) else { return nil }
        // Cheap first: no dictionary word of two or more characters covers it (我的书, 吃了), no split.
        let longest = min(dict.maxWordLength, 8)
        var covered = false
        for length in stride(from: 2, through: longest, by: 1) where !covered {
            for start in max(0, index - length + 1)...index where start + length <= passage.count {
                if dict.contains(String(passage[start..<(start + length)])) { covered = true; break }
            }
        }
        guard covered, let r = Segmenter.enclosingWord(of: index..<(index + 1), in: passage, dict: dict),
              let first = dict.senses(for: String(passage[r])).first else { return nil }
        let syllables = first.pinyin.lowercased().split(separator: " ")
        guard syllables.count == r.count else { return nil }
        let here = String(syllables[index - r.lowerBound])
        return Reading.same(here, fixed.reading) ? nil : here
    }
}
