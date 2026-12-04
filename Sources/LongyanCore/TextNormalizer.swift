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

/// What language a selection is in, as far as the characters say. Unsure is `mandarin`: a card
/// that calls Chinese text Japanese is worse than one that says nothing.
package enum TextKind: String, Sendable, Codable {
    case mandarin
    /// Kana among the characters: the dictionary's readings and meanings are not this text's.
    case japanese
    /// Written Cantonese (嘅, 咗, 冇…): the readings shown are Mandarin.
    case cantonese
    /// Kana or a Cantonese word somewhere near, too little to say (a Japanese title in a
    /// Chinese sentence). Cards treat it as Mandarin.
    case mixed
    case noChinese

    /// Whether a meaning can be picked for a word of this text. Not for Japanese: the list
    /// holds the Chinese word's meanings, and none of them is right to pick.
    package var picksMeanings: Bool { self != .japanese }
}

/// Text as the cards read it: the passage with what an app or a page layout put into it taken
/// out, and the selection moved onto the same characters.
package struct CleanText: Sendable {
    package let passage: [Character]
    /// The selection in `passage`. Empty stays empty: the pointed character's new index.
    package let range: Range<Int>
    /// What language the sentence around the selection is in.
    package let kind: TextKind
    /// The selection sits inside title marks: 《三体》, or 流浪 in 《流浪地球》.
    package let inTitleMarks: Bool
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
    ///
    /// `readings` gives a character's readings from the dictionary, for the ruby rule. Without
    /// it no pinyin is removed.
    package static func normalize(_ passage: [Character], range: Range<Int>, origin: ReadOrigin.Source,
                                  readings: ((Character) -> [String])? = nil) -> CleanText {
        var text: [Kept] = passage.enumerated().map { ($0.element, $0.offset) }
        var cleaned: Cleaned = []
        /// Runs one rule; true when it changed the text. Every rule but the invisible one only
        /// removes characters, so for them the same count is the same text: comparing every
        /// character of a long text after each rule cost more than the rules.
        func run(_ rule: Cleaned, _ pass: ([Kept]) -> [Kept]) -> Bool {
            let out = pass(text)
            guard out.count != text.count || (rule == .invisible && zip(out, text).contains(where: { $0.c != $1.c })) else { return false }
            cleaned.insert(rule)
            text = out
            return true
        }
        // What one rule takes out can leave something for an earlier one (pinyin gone from
        // between spaced characters), so they run until nothing changes: cleaning clean text
        // changes nothing. Ordinary text passes once.
        // Taking a line wrap out, or a citation off the end, leaves nothing for another rule.
        for _ in 0..<4 {
            var changed = run(.invisible, dropInvisible)
            changed = run(.unwrapped, unwrap) || changed
            changed = run(.spaced, closeUp) || changed
            changed = run(.ruby) { dropRuby($0, readings: readings) } || changed
            if origin == .clipboard { _ = run(.citation, cutCitation) }
            if !changed || cleaned.subtracting([.unwrapped, .citation]).isEmpty { break }
        }
        let kept = text.map(\.c), source = text.map(\.at)
        let mapped = map(range, source: source)
        let trimmed = trim(mapped, in: kept)
        if trimmed != mapped { cleaned.insert(.trimmed) }
        return CleanText(passage: kept, range: trimmed, kind: kind(of: kept, range: trimmed), inTitleMarks: inTitleMarks(trimmed, in: kept),
                         cleaned: cleaned, source: source)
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

    // MARK: What the text is

    /// Kana letters. Not the marks beside them (・ ー ゛ ゜ ヽ ヾ and the half-width ones), which
    /// Chinese text uses in names and emoticons.
    static func isKana(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value, v >= 0x3041 else { return false }
        return (0x3041...0x3096).contains(v) || (0x30A1...0x30FA).contains(v) || (0x31F0...0x31FF).contains(v)
            || (0xFF66...0xFF6F).contains(v) || (0xFF71...0xFF9D).contains(v)
    }

    /// Hiragana letters: the endings and particles Japanese writes among its characters
    /// (します, の, を). Mandarin text borrows words in katakana (カラオケ, アニメ), so katakana
    /// among the characters is no sign of Japanese.
    static func isHiragana(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x3096).contains(v)
    }

    /// Words of written Cantonese that Mandarin text doesn't use.
    private static let cantonese: Set<Character> = ["嘅", "咗", "冇", "哋", "嚟", "佢", "唔", "乜", "啲", "喺", "睇", "嘢"]
    /// The same by code point, which is quicker to ask on a long text than the characters.
    private static let cantoneseScalars = Set(cantonese.compactMap { $0.unicodeScalars.first?.value })
    /// Characters Mandarin writes all the time and Japanese doesn't: with one of them in the
    /// sentence, kana beside it is a quoted word, not the language of the sentence.
    private static let mandarinOnly: Set<Character> = ["你", "您", "她", "们", "們", "这", "這", "吗", "嗎", "呢", "吧", "啊", "很", "沒", "么", "麼", "吃", "说", "說", "对", "个"]

    /// The sentence around `range`, to its end marks or a line break, 160 characters each way at most.
    static func sentence(around range: Range<Int>, in passage: [Character]) -> Range<Int> {
        let stops: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "\n", "\r\n", "\r", "\u{2029}"]
        var lo = min(range.lowerBound, passage.count), hi = min(range.upperBound, passage.count)
        while lo > 0, !stops.contains(passage[lo - 1]), range.lowerBound - lo < 160 { lo -= 1 }
        while hi < passage.count, !stops.contains(passage[hi]), hi - range.upperBound < 160 { hi += 1 }
        return lo..<hi
    }

    /// What language the selection is in, from the sentence around it. An empty range is the
    /// character pointed at. A pure function of the cleaned text, so its mistakes can be counted
    /// on fixed sentences (`--clean-file`).
    ///
    /// Japanese: hiragana written in among the characters (a run of kana and Chinese
    /// characters with both in it, so the kana of an emoticon doesn't count), at least two
    /// different hiragana, and either hiragana in the selection or hiragana a third or more of
    /// the sentence's hiragana and Chinese characters. Katakana alone is a loanword in a
    /// Mandarin sentence (他喜欢カラオケ。) and says nothing. Never with a character only Mandarin uses in the selection, and
    /// only by kana in the selection with one elsewhere in the sentence. Cantonese: one of
    /// its own words in the sentence.
    static func kind(of passage: [Character], range: Range<Int>) -> TextKind {
        let target = range.isEmpty ? range.lowerBound..<min(range.lowerBound + 1, passage.count) : range
        guard passage[target].contains(where: isCJK) else { return .noChinese }
        let bounds = sentence(around: target, in: passage)
        // Almost all text ends here: no kana and no Cantonese word in the sentence.
        guard passage[bounds].contains(where: { isKana($0) || $0.unicodeScalars.first.map { cantoneseScalars.contains($0.value) } == true && cantonese.contains($0) })
        else { return .mandarin }

        // Hiragana written in among the characters, and how much of the sentence it is.
        var written: [Int] = [], chinese = 0
        var i = bounds.lowerBound
        while i < bounds.upperBound {
            guard isKana(passage[i]) || isCJK(passage[i]) else { i += 1; continue }
            var end = i, kana: [Int] = [], han = 0
            while end < bounds.upperBound, isKana(passage[end]) || isCJK(passage[end]) {
                if isHiragana(passage[end]) { kana.append(end) } else if isCJK(passage[end]) { han += 1 }
                end += 1
            }
            chinese += han
            if han > 0 { written += kana }
            i = end
        }
        if Set(written.map { passage[$0] }).count >= 2, !passage[target].contains(where: mandarinOnly.contains) {
            if written.contains(where: target.contains) { return .japanese }
            if !passage[bounds].contains(where: mandarinOnly.contains), written.count * 3 >= written.count + chinese { return .japanese }
        }
        // 唔 alone is also a sound people make in Mandarin text (唔，好的): a word only before a
        // character. 乜斜 is a Mandarin word.
        let marked = bounds.contains { i in
            guard cantonese.contains(passage[i]) else { return false }
            let next = i + 1 < bounds.upperBound ? passage[i + 1] : nil
            if passage[i] == "唔" { return next.map(isCJK) ?? false }
            return !(passage[i] == "乜" && next == "斜")
        }
        if marked, written.isEmpty { return .cantonese }
        return marked || !written.isEmpty ? .mixed : .mandarin
    }

    /// Whether the selection sits inside 《 》: the nearest title mark before it opens, the
    /// nearest after it closes, both within 40 characters on the same line, and none inside it.
    static func inTitleMarks(_ range: Range<Int>, in passage: [Character]) -> Bool {
        let target = range.isEmpty ? range.lowerBound..<min(range.lowerBound + 1, passage.count) : range
        guard !target.isEmpty, !passage[target].contains(where: { $0 == "《" || $0 == "》" }) else { return false }
        /// The first title mark from `start` going by `step`, if a line break doesn't come first.
        func mark(from start: Int, by step: Int) -> Character? {
            var i = start
            while passage.indices.contains(i), abs(i - start) < 40, !passage[i].isNewline {
                if passage[i] == "《" || passage[i] == "》" { return passage[i] }
                i += step
            }
            return nil
        }
        return mark(from: target.lowerBound - 1, by: -1) == "《" && mark(from: target.upperBound, by: 1) == "》"
    }

    // MARK: Invisible characters

    /// Characters that draw nothing and split a word for everything that reads the text: the
    /// zero-width space and non-joiner, the word joiner, the byte-order mark, the soft hyphen,
    /// and the object replacement character Chromium puts where an inline element (an icon) was.
    private static let invisible: Set<UInt32> = [0x200B, 0x200C, 0x2060, 0xFEFF, 0x00AD, 0xFFFC]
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
        guard text.contains(where: { $0.c.unicodeScalars.first.map { $0.value == 0x20 || $0.value == 0x3000 } == true }),
              text.indices.contains(where: space) else { return text }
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
            // A character with another right after it is a word's start, not this layout; a
            // mark of punctuation isn't (。 with the next line joined on after it).
            if chinese(end + 1), chinese(end) { members.removeLast() }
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
    /// A letter with a tone mark. Its first scalar is Latin, so the test asks the set only
    /// about Latin letters: hashing every Chinese character of a long text was most of the
    /// rule's time.
    private static func isToneLetter(_ c: Character) -> Bool {
        guard !c.isASCII, let v = c.unicodeScalars.first?.value, v < 0x2000 else { return false }
        return toneLetters.contains(c)
    }
    private static let opening: Set<Character> = ["(", "（"], closing: Set<Character> = [")", "）"]

    /// Pinyin letters as the ruby rule compares them: small, without tone marks, ü (and the v
    /// and u: typed for it) as u. Anything else (a tone number, a space, an apostrophe) is left out.
    static func toneless(_ text: some Sequence<Character>) -> [Character] {
        var out: [Character] = []
        for c in text {
            guard let base = c.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.first, base.isASCII else {
                continue
            }
            let b = Character(base)
            guard b.isLetter else { continue }
            out.append(b == "v" ? "u" : b)
        }
        return out
    }

    /// Pages and books for beginners put pinyin over the characters, and apps read it as text
    /// after each one (你nǐ好hǎo), or after each word (你好nǐhǎo), so no word is found. Ruby is
    /// the reading of the characters just before it, and that is the test: a run of pinyin
    /// right after Chinese characters goes when its syllables, without tones, are the
    /// dictionary's reading of those characters (`readings`). Pinyin that is content is not
    /// the reading of what comes before it: a name or place (我叫Lǐ Míng, 去了Chóngqìng), a
    /// pronunciation the sentence talks about (“妈”读mā), a word in another language (café).
    /// A bare run has a tone mark in each word; in brackets right after a character, 字(zì), one
    /// is enough. In text that has ruby, a syllable written without a mark (的de) goes too when
    /// it is the reading. Without `readings` nothing goes.
    static func dropRuby(_ text: [Kept], readings: ((Character) -> [String])?) -> [Kept] {
        guard let readings, text.contains(where: { isToneLetter($0.c) }) else { return text }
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
        /// Each character's readings, toneless, asked once.
        var known: [Character: [[Character]]] = [:]
        func read(_ c: Character) -> [[Character]] {
            if let r = known[c] { return r }
            var r = Set(readings(c).map { toneless($0) }.filter { !$0.isEmpty }).map { $0 }
            if c == "儿" || c == "兒" { r.append(["r"]) }   // 哪儿 nǎr, 这儿 zhèr
            known[c] = r
            return r
        }
        /// Whether the letters of `i..<end` are the reading of the characters right before
        /// `after` (`i`, or the bracket before it): from the last character back, each one's
        /// reading (any of them) takes the letters before those already read, until all are
        /// read at a character's start.
        func isReading(_ i: Int, _ end: Int, after: Int? = nil) -> Bool {
            let letters = toneless(text[i..<end].map(\.c))
            guard !letters.isEmpty else { return false }
            var ends: Set<Int> = [letters.count]
            var j = (after ?? i) - 1
            while chinese(j), !ends.isEmpty {
                var next: Set<Int> = []
                for e in ends {
                    for r in read(text[j].c) where r.count <= e && letters[(e - r.count)..<e].elementsEqual(r) { next.insert(e - r.count) }
                }
                if next.contains(0) { return true }
                ends = next
                j -= 1
            }
            return false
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
            // Part of something longer (a digit, a letter of another script): not pinyin. A
            // character after it is no part of it, numerals (三) too.
            if let c = at(end), !isCJK(c), c.isNumber || c.isLetter { return nil }
            return toned ? end : nil
        }
        var gone = Set<Int>()
        var i = 1
        while i < text.count {
            guard chinese(i - 1) else { i += 1; continue }
            if opening.contains(text[i].c), let end = run(i + 1, loose: true), let close = at(end), closing.contains(close) {
                if isReading(i + 1, end, after: i) { gone.formUnion(i..<(end + 1)) }
                i = end + 1
            } else if let end = run(i) {
                if isReading(i, end) { gone.formUnion(i..<end) }
                i = end
            } else {
                i += 1
            }
        }
        guard !gone.isEmpty else { return text }
        // Syllables with no mark, right after a character and with nothing Latin after them.
        i = 1
        while i < text.count {
            guard chinese(i - 1), !gone.contains(i), letter(i) else { i += 1; continue }
            let w = word(i)
            let closed: Bool
            switch at(w.end) {
            case nil: closed = true
            case " "?: closed = chinese(w.end + 1)
            case let c?: closed = isCJK(c) || !(c.isLetter || c.isNumber)
            }
            if !w.toned, closed, isReading(i, w.end) { gone.formUnion(i..<w.end) }
            i = w.end
        }
        // Pinyin with a space after it and a character after that (学xué 生shēng): the space goes too.
        for i in text.indices where text[i].c == " " && gone.contains(i - 1) && chinese(i + 1) { gone.insert(i) }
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
        /// No white space is past U+3000, so a Chinese character is passed without asking.
        func white(_ c: Character) -> Bool { (c.unicodeScalars.first?.value ?? 0) <= 0x3000 && c.isWhitespace }
        var i = 0
        while i < text.count {
            guard white(text[i].c) else { i += 1; continue }
            var end = i, breaks = 0
            while end < text.count, white(text[end].c) {
                if text[end].c.isNewline { breaks += 1 }
                end += 1
            }
            if breaks >= 2, i > 0, end < text.count { blanks.append((i, end)) }
            i = end
        }
        // Only as much of each paragraph as the longest start: the whole rest of the text for
        // every blank line made long copied text take seconds.
        let longest = citationStarts.map(\.count).max() ?? 0
        func start(_ from: Int) -> String { String(text[from...].prefix(longest).map(\.c)) }
        if let books = blanks.last(where: { b in citationStarts.contains { start(b.next).hasPrefix($0) } }) {
            return Array(text[..<books.from])
        }
        if let last = blanks.last, citationHolds.contains(where: String(text[last.next...].map(\.c)).contains) {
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
        // Digits stay: 2023年 or 100元 is what was meant. So does a unit or currency sign on a
        // number: 下跌了1.5%, 30℃, ¥200, -5℃, +3.
        func keep(_ c: Character) -> Bool { isCJK(c) || c.isLetter || c.isNumber }
        while lo < hi, !keep(passage[lo]), !(signsBefore.contains(passage[lo]) && lo + 1 < hi && passage[lo + 1].isNumber) { lo += 1 }
        while hi > lo, !keep(passage[hi - 1]), !(signsAfter.contains(passage[hi - 1]) && hi - 2 >= lo && passage[hi - 2].isNumber) { hi -= 1 }
        return lo..<hi
    }

    /// Signs kept at the end of a selection after a digit, and at its start before one.
    private static let signsAfter: Set<Character> = ["%", "％", "‰", "℃", "℉", "°", "′", "″"]
    private static let signsBefore: Set<Character> = ["¥", "￥", "$", "＄", "€", "£", "￡", "-", "−", "+", "±", "－", "＋"]
}
