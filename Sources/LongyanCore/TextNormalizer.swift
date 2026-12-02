import Foundation

/// Which cleaning rules changed the text.
package struct Cleaned: OptionSet, Sendable, Codable, Equatable {
    package let rawValue: Int
    package init(rawValue: Int) { self.rawValue = rawValue }
    package static let invisible = Cleaned(rawValue: 1 << 0)
    package static let unwrapped = Cleaned(rawValue: 1 << 1)
    package static let spaced = Cleaned(rawValue: 1 << 2)
    package static let ruby = Cleaned(rawValue: 1 << 3)
    package static let citation = Cleaned(rawValue: 1 << 4)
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
    /// mapped once at the end (`map`). Text with nothing the rules look for comes back as it was.
    package static func normalize(_ passage: [Character], range: Range<Int>, origin: ReadOrigin.Source) -> CleanText {
        var text: [Kept] = passage.enumerated().map { ($0.element, $0.offset) }
        var cleaned: Cleaned = []
        /// Runs one rule; true when it changed the text.
        func run(_ rule: Cleaned, _ pass: ([Kept]) -> [Kept]) -> Bool {
            let out = pass(text)
            guard out.count != text.count || zip(out, text).contains(where: { $0.c != $1.c }) else { return false }
            cleaned.insert(rule)
            text = out
            return true
        }
        // What one rule takes out can leave something for an earlier one (pinyin gone from
        // between spaced characters), so they run until nothing changes: cleaning clean text
        // changes nothing. Ordinary text passes once.
        for _ in 0..<4 {
            var changed = run(.invisible, dropInvisible)
            changed = run(.unwrapped, unwrap) || changed
            changed = run(.spaced, closeUp) || changed
            changed = run(.ruby, dropRuby) || changed
            if origin == .clipboard { changed = run(.citation, cutCitation) || changed }
            if !changed || cleaned.subtracting(.unwrapped).isEmpty { break }
        }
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

    // MARK: Invisible characters

    /// Characters that draw nothing and split a word for everything that reads the text: the
    /// zero-width space and non-joiner, the word joiner, the byte-order mark, the soft hyphen.
    private static let invisible: Set<UInt32> = [0x200B, 0x200C, 0x2060, 0xFEFF, 0x00AD]
    private static let joiner: UInt32 = 0x200D

    /// They go wherever they stand alone. A zero-width joiner or non-joiner belongs to the
    /// character before it, so that character is rewritten without it, but only a Chinese one:
    /// in an emoji sequence, and in scripts that spell with them, they stay.
    static func dropInvisible(_ text: [Kept]) -> [Kept] {
        func marked(_ c: Character) -> Bool {
            !c.isASCII && c.unicodeScalars.contains { invisible.contains($0.value) || $0.value == joiner }
        }
        guard text.contains(where: { marked($0.c) }) else { return text }
        var out: [Kept] = []
        out.reserveCapacity(text.count)
        for k in text {
            guard marked(k.c) else { out.append(k); continue }
            let scalars = k.c.unicodeScalars
            if scalars.count == 1 { continue }
            guard isCJK(k.c) else { out.append(k); continue }
            var bare = String.UnicodeScalarView()
            bare.append(contentsOf: scalars.filter { !invisible.contains($0.value) && $0.value != joiner })
            for c in String(bare) { out.append((c, k.at)) }
        }
        return out
    }

    // MARK: Spaced characters

    /// Some PDFs and justified pages put a space between every character (经 济 发 展), so each
    /// reads as its own word. Three or more Chinese characters in a row, each alone between
    /// single spaces (plain or full-width), lose the spaces; Chinese punctuation spaced the
    /// same way goes with them. Two characters stay apart: "中 国" may be typed that way on
    /// purpose. A run starts and ends at a character with no other right against it, so words
    /// set apart by spaces (在吗 我到了) keep theirs.
    static func closeUp(_ text: [Kept]) -> [Kept] {
        func space(_ i: Int) -> Bool { text.indices.contains(i) && (text[i].c == " " || text[i].c == "\u{3000}") }
        guard text.indices.contains(where: space) else { return text }
        func chinese(_ i: Int) -> Bool { text.indices.contains(i) && isCJK(text[i].c) }
        func member(_ i: Int) -> Bool {
            guard text.indices.contains(i) else { return false }
            return isCJK(text[i].c) || (!text[i].c.isASCII && text[i].c.isPunctuation)
        }
        var drop: Set<Int> = []
        var i = 0
        while i < text.count {
            guard member(i), !chinese(i - 1) else { i += 1; continue }
            var members = [i]
            while let last = members.last, space(last + 1), member(last + 2) { members.append(last + 2) }
            let end = members[members.count - 1]
            if chinese(end + 1) { members.removeLast() }
            if members.filter(chinese).count >= 3 {
                for m in members.dropLast() { drop.insert(m + 1) }
            }
            i = end + 1
        }
        guard !drop.isEmpty else { return text }
        return text.indices.filter { !drop.contains($0) }.map { text[$0] }
    }

    // MARK: Ruby

    /// The vowels pinyin marks with a tone, and the few consonants. A mark typed as its own
    /// code point after the vowel is the same character to Swift.
    private static let toneLetters: Set<Character> = Set("āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜńňǹḿĀÁǍÀĒÉĚÈŌÓǑÒ")
    /// Syllables often written with no tone mark over a character: 的 de, 了 le, 们 men.
    private static let neutralSyllables: Set<String> = [
        "a", "ba", "bian", "bo", "bu", "de", "er", "ge", "guo", "la", "lai", "le", "li", "lou", "ma", "me", "men",
        "mian", "na", "ne", "o", "qu", "shang", "shi", "tian", "tou", "wa", "xia", "ya", "yi", "yo", "zhe", "zhi", "zi",
    ]
    private static let opening: Set<Character> = ["(", "（"], closing: Set<Character> = [")", "）"]

    /// Pages and books for beginners put pinyin over the characters, and apps read it as text
    /// after each one (你nǐ好hǎo), so no word is found. A run of pinyin with a tone mark right
    /// after a Chinese character goes, when the text has two or more such runs: one alone may
    /// be a word someone wrote. In text that has them, a syllable written without a mark
    /// (的de) goes too. Pinyin in brackets right after a character, 字(zì), always goes.
    static func dropRuby(_ text: [Kept]) -> [Kept] {
        guard text.contains(where: { !$0.c.isASCII && toneLetters.contains($0.c) }) else { return text }
        func at(_ i: Int) -> Character? { text.indices.contains(i) ? text[i].c : nil }
        func chinese(_ i: Int) -> Bool { at(i).map(isCJK) ?? false }
        func letter(_ i: Int) -> Bool {
            guard let c = at(i) else { return false }
            return (c.isASCII && c.isLetter) || c == "ü" || c == "Ü" || toneLetters.contains(c)
        }
        /// The pinyin word starting at `i`: where it ends, and whether it has a tone mark.
        func word(_ i: Int) -> (end: Int, toned: Bool) {
            var j = i, toned = false
            while letter(j) || (j > i && (at(j) == "'" || at(j) == "’") && letter(j + 1)) {
                if let c = at(j), toneLetters.contains(c) { toned = true }
                j += 1
            }
            return (j, toned)
        }
        /// Pinyin words one space apart, from `i`: where the run ends, or nil when this is not
        /// pinyin. Each word has a tone mark; in brackets (`loose`) one of them is enough.
        func run(_ i: Int, loose: Bool = false) -> Int? {
            var end = i, toned = false
            while true {
                let w = word(end)
                guard w.end > end, w.toned || loose else { return nil }
                toned = toned || w.toned
                end = w.end
                guard at(end) == " ", letter(end + 1), word(end + 1).toned || loose else { break }
                end += 1
            }
            // Part of something longer (a digit, a letter of another script): not pinyin.
            if let c = at(end), c.isNumber || (c.isLetter && !isCJK(c)) { return nil }
            return toned ? end : nil
        }
        var bracketed: [Range<Int>] = [], bare: [Range<Int>] = []
        var i = 1
        while i < text.count {
            guard chinese(i - 1) else { i += 1; continue }
            if opening.contains(text[i].c), let end = run(i + 1, loose: true), let close = at(end), closing.contains(close) {
                bracketed.append(i..<(end + 1))
                i = end + 1
            } else if let end = run(i) {
                bare.append(i..<end)
                i = end
            } else {
                i += 1
            }
        }
        var gone = Set(bracketed.flatMap { Array($0) })
        if bare.count >= 2 {
            gone.formUnion(bare.flatMap { Array($0) })
            // Syllables with no mark, right after a character and with nothing Latin after them.
            var i = 1
            while i < text.count {
                guard chinese(i - 1), !gone.contains(i), letter(i) else { i += 1; continue }
                let w = word(i)
                let closed: Bool
                switch at(w.end) {
                case nil: closed = true
                case " "?: closed = chinese(w.end + 1)
                case let c?: closed = isCJK(c) || !(c.isLetter || c.isNumber)
                }
                if !w.toned, closed, neutralSyllables.contains(String(text[i..<w.end].map(\.c))) { gone.formUnion(i..<w.end) }
                i = w.end
            }
            // Pinyin with a space after it and a character after that (学xué 生shēng): the space goes too.
            for i in text.indices where text[i].c == " " && gone.contains(i - 1) && chinese(i + 1) { gone.insert(i) }
        }
        guard !gone.isEmpty else { return text }
        return text.indices.filter { !gone.contains($0) }.map { text[$0] }
    }

    // MARK: Citation

    /// How the block Books adds to copied text starts, in English and Chinese, and what the
    /// paragraph Kindle adds has in it.
    private static let citationStarts = ["Excerpt From", "摘录来自", "摘錄自", "摘錄來自"]
    private static let citationHolds = ["Kindle Edition", "Kindle 版", "Kindle版"]

    /// Books and Kindle add where the text is from to what is copied: after a blank line,
    /// "Excerpt From", the title, the author and a copyright line (Books), or one paragraph
    /// ending "Kindle Edition." Only copied text has it, so only copied text is looked at. It
    /// is cut from the blank line on, and a copied word is a word alone again.
    static func cutCitation(_ text: [Kept]) -> [Kept] {
        guard text.contains(where: { $0.c.isNewline }) else { return text }
        // Each blank line: where its white space starts, and where the paragraph after it does.
        var blanks: [(from: Int, next: Int)] = []
        var i = 0
        while i < text.count {
            guard text[i].c.isWhitespace else { i += 1; continue }
            var end = i, breaks = 0
            while end < text.count, text[end].c.isWhitespace {
                if text[end].c.isNewline { breaks += 1 }
                end += 1
            }
            if breaks >= 2, i > 0, end < text.count { blanks.append((i, end)) }
            i = end
        }
        func paragraph(_ from: Int) -> String { String(text[from...].map(\.c)) }
        if let books = blanks.last(where: { b in citationStarts.contains { paragraph(b.next).hasPrefix($0) } }) {
            return Array(text[..<books.from])
        }
        if let last = blanks.last, citationHolds.contains(where: { paragraph(last.next).contains($0) }) {
            return Array(text[..<last.from])
        }
        return text
    }

    // MARK: Line wraps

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
