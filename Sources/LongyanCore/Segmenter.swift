import Foundation

package func isCJK(_ c: Character) -> Bool {
    c.unicodeScalars.contains { s in
        (0x4E00...0x9FFF).contains(s.value) || (0x3400...0x4DBF).contains(s.value) ||
        (0x20000...0x2A6DF).contains(s.value) || (0xF900...0xFAFF).contains(s.value) ||
        (0x2A700...0x323AF).contains(s.value) || (0x2F800...0x2FA1F).contains(s.value) ||
        s.value == 0x3007   // 〇, as in 二〇二三年
    }
}

/// Simplified or traditional: the tokenizer splits 我們 and 覺得 when told it's simplified.
package func chineseScript(of text: String) -> ChineseScript { Platform.wordBreaker.script(of: text) }

/// The word under the cursor and the passage around it.
package struct WordInContext {
    package let word: String
    package let passage: [Character]
    package let wordRange: Range<Int>      // character offsets into passage
    package let alternatives: [String]     // other dictionary words covering the same character

    package init(word: String, passage: [Character], wordRange: Range<Int>, alternatives: [String]) {
        self.word = word; self.passage = passage; self.wordRange = wordRange; self.alternatives = alternatives
    }

    /// Where the sentence holding the word starts and ends in the passage.
    private var sentenceBounds: Range<Int> {
        let stops: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "\n", "\r\n", "\r", "\u{2029}"]
        var lo = wordRange.lowerBound, hi = wordRange.upperBound
        while lo > 0, !stops.contains(passage[lo - 1]), wordRange.lowerBound - lo < 160 { lo -= 1 }
        while hi < passage.count, !stops.contains(passage[hi]), hi - wordRange.upperBound < 160 { hi += 1 }
        if hi < passage.count { hi += 1 }   // keep the closing punctuation
        return lo..<hi
    }

    package var sentence: String {
        String(passage[sentenceBounds]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The sentence alone with the word bracketed; a fallback when the wider passage is rejected.
    /// Bracketed where it is, not where it first appears: in 行不行，这一行很难 the second 行 is the one.
    package var markedSentence: String {
        let b = sentenceBounds
        return (String(passage[b.lowerBound..<wordRange.lowerBound]) + "【" + word + "】"
                + String(passage[wordRange.upperBound..<b.upperBound])).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Up to ~240 characters around the word with the word bracketed 【】, for the model.
    var markedPassage: String {
        let lo = max(0, wordRange.lowerBound - 160), hi = min(passage.count, wordRange.upperBound + 80)
        return String(passage[lo..<wordRange.lowerBound]) + "【" + word + "】" + String(passage[wordRange.upperBound..<hi])
    }
}

package enum Segmenter {
    /// Finds the dictionary word covering `index`.
    /// Prefers the system tokenizer's word (it reads context: 研究/生命 vs 研究生),
    /// unless a longer dictionary entry of 4+ characters (usually an idiom) contains it.
    package static func word(at index: Int, in passage: [Character], dict: CEDict) -> WordInContext? {
        guard passage.indices.contains(index), isCJK(passage[index]) else { return nil }

        // Every dictionary word that covers index, longest first.
        var covering: [Range<Int>] = []
        let maxLen = min(dict.maxWordLength, 12)
        for start in max(0, index - maxLen + 1)...index {
            for len in stride(from: min(maxLen, passage.count - start), through: 1, by: -1) where start + len > index {
                let r = start..<(start + len)
                if r.allSatisfy({ isCJK(passage[$0]) }), dict.contains(String(passage[r])) { covering.append(r) }
            }
        }
        covering.sort { $0.count != $1.count ? $0.count > $1.count : $0.lowerBound < $1.lowerBound }

        let tokens = tokenizerWords(around: index, in: passage, dict: dict)
        let token = tokens.first { $0.contains(index) }
        var chosen: Range<Int>
        if let t = token, dict.contains(String(passage[t])) {
            chosen = t
            // A lone character that begins a dictionary word usually belongs to it (长得, not 长),
            // but not when the rest is an aspect particle the tokenizer split off: 他得了感冒 is
            // 得 "to catch" + 了, not 得了 "all right!". Traditional is compared once simplified:
            // 看著 is 看 + 着, but 顯著 is one word.
            // Nor when the word would cut the next token in half: 和 in 和|美国 isn't 和美.
            if t.count == 1, let word = covering.first(where: { $0.lowerBound == t.lowerBound && $0.count > 1 }),
               !(word.count == 2 && "了着过".contains(dict.simplified(String(passage[word])).last!)),
               !tokens.contains(where: { $0.lowerBound < word.upperBound && word.upperBound < $0.upperBound }) {
                chosen = word
            }
            if let longer = covering.first, longer.count >= 4, longer.count > t.count,
               longer.lowerBound <= t.lowerBound, longer.upperBound >= t.upperBound {
                chosen = longer
            }
        } else if let longest = covering.first {
            chosen = longest
        } else {
            chosen = index..<(index + 1)
        }

        let word = String(passage[chosen])
        let alternatives = covering.map { String(passage[$0]) }.filter { $0 != word }
        var unique: [String] = []
        for a in alternatives where !unique.contains(a) { unique.append(a) }
        return WordInContext(word: word, passage: passage, wordRange: chosen, alternatives: Array(unique.prefix(4)))
    }

    /// The tokenizer's words around `index`, after the same repair phrase cards get: a longer
    /// word cut after its first character is split back out (有加|拿|大 → 有|加拿大).
    private static func tokenizerWords(around index: Int, in passage: [Character], dict: CEDict) -> [Range<Int>] {
        let lo = max(0, index - 40), hi = min(passage.count, index + 40)
        let tokens = tokenizer(lo..<hi, in: passage).map { Cut(range: $0, by: .tokenizer) }
        return resplitStraddled(tokens, in: passage, dict: dict).map(\.range)
    }
}

/// One unit of a highlighted phrase.
package struct PhraseToken: Identifiable, Sendable {
    package let id: Int
    package let text: String
    package let range: Range<Int>      // character offsets into the passage
}

// MARK: - The split
//
// The one place text is split, in layers (Split.swift holds the result and what is read off it):
//
//   L0  tokenizer   the platform's word splitter, `Platform.wordBreaker`: NLTokenizer on the
//                   Mac, the tagger on Windows. Nothing above this layer asks which it is.
//   L1  cover       every token becomes a piece; a token the dictionary lacks is split by
//                   longest match, and Chinese the tokenizer left out is split again
//   L2  repairs     `repairs`, in order: each takes the pieces and gives back pieces
//   L3  merge       neighbouring pieces that make a dictionary word of 3+ become one unit
//
// L1 to L3 are our rules and are the same on every platform.

package extension Segmenter {
    /// Splits `window` of the passage. Uses the system tokenizer for boundaries, splits tokens
    /// the dictionary doesn't know by longest match, then merges tokens that together form a
    /// longer dictionary word (有/意思 → 有意思, idioms). The tokenizer reads context, so the
    /// same characters can come out differently in another window.
    static func split(_ passage: [Character], window: Range<Int>, dict: CEDict) -> Split {
        var cuts = cover(window, in: passage, dict: dict)
        for repair in repairs { cuts = repair(cuts, passage, dict) }
        let pieces = cuts.map { Split.Piece(range: $0.range, kind: Split.kind(of: $0.range, in: passage), by: $0.by) }
        let units = merge(cuts, in: passage, dict: dict)
        // What `Split.snap` and `Split.enclosing` rest on: L1 and L2 only make a piece of two or
        // more characters with Chinese in it out of a dictionary word, and so does L3.
        assert(units.allSatisfy { r in r.count < 2 || !r.contains(where: { isCJK(passage[$0]) }) || dict.contains(String(passage[r])) })
        return Split(passage: passage, window: window, pieces: pieces, units: units)
    }

    /// The rows of a phrase card for the selected range.
    static func phrase(_ range: Range<Int>, in passage: [Character], dict: CEDict) -> [PhraseToken] {
        split(passage, window: range, dict: dict).rows(in: range)
    }

    /// A piece while it is being made: its range and the layer that made it.
    private struct Cut {
        var range: Range<Int>
        var by: Split.Rule
    }

    /// L2, in the order the rules run.
    private static let repairs: [@Sendable ([Cut], [Character], CEDict) -> [Cut]] = [
        { resplitStraddled($0, in: $1, dict: $2) },
        { resplitAdverbs($0, in: $1, dict: $2) },
        { rejoinSingles($0, in: $1, dict: $2) },
    ]

    /// L3: runs of pieces that form a dictionary word of 3+ characters become one unit.
    private static func merge(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Range<Int>] {
        var merged: [Range<Int>] = []
        var i = 0
        while i < pieces.count {
            var best = i
            var j = i + 1
            while j < pieces.count, pieces[j].range.upperBound - pieces[i].range.lowerBound <= dict.maxWordLength {
                let candidate = pieces[i].range.lowerBound..<pieces[j].range.upperBound
                if pieces[j].range.lowerBound == pieces[j - 1].range.upperBound, candidate.count >= 3,
                   dict.contains(String(passage[candidate])) { best = j }
                j += 1
            }
            merged.append(pieces[i].range.lowerBound..<pieces[best].range.upperBound)
            i = best + 1
        }
        return merged
    }

    /// Degree adverbs that the tokenizer (and longest match) glue onto the next character:
    /// 真心|疼 should be 真|心疼. (Broader sets broke 别人|家 and 好几|天.)
    static let leadingAdverbs: Set<Character> = ["真", "很", "太", "最", "更", "挺", "超"]
    /// Characters that don't start a rejoined pair (我去, 你好, 的话, 得很, 把门 are wrong in running text)
    /// or end one (家的, 中的, 这不).
    private static let noJoinFirst: Set<Character> = leadingAdverbs.union(["的", "得", "地", "了", "我", "你", "他", "她", "它", "把", "被"])
    private static let noJoinSecond: Set<Character> = ["的", "得", "地", "了", "不"]

    /// AB|C → A|BC when A is an adverb, BC is a dictionary word and C on its own is not
    /// joined to anything after it.
    private static func resplitAdverbs(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        var out = pieces
        var i = 0
        while i + 1 < out.count {
            let ab = out[i].range, c = out[i + 1].range
            if ab.count == 2, c.count == 1, ab.upperBound == c.lowerBound, leadingAdverbs.contains(passage[ab.lowerBound]),
               dict.contains(String(passage[(ab.lowerBound + 1)..<c.upperBound])) {
                out[i] = Cut(range: ab.lowerBound..<(ab.lowerBound + 1), by: .adverb)
                out[i + 1] = Cut(range: (ab.lowerBound + 1)..<c.upperBound, by: .adverb)
            }
            i += 1
        }
        return out
    }

    /// A|BC|D → A|BCD when the tokenizer cut a longer word's first character onto the token
    /// before it: in 北美洲主要有加拿大和美国 it gives 有加|拿|大, which should be 有|加拿大. BCD
    /// must be a dictionary word of 3+ characters ending on a token boundary, and A a word
    /// or a single character.
    private static func resplitStraddled(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        var out = pieces
        if noResplit { return out }
        var i = 0
        while i + 1 < out.count {
            let p = out[i].range
            var done = false
            if p.count >= 2 {
                for cut in (p.lowerBound + 1)..<p.upperBound where !done {
                    let head = p.lowerBound..<cut
                    guard head.count == 1 || dict.contains(String(passage[head])) else { continue }
                    // The longest word from `cut` that ends where a later token ends.
                    var j = out.count - 1
                    while j > i && !done {
                        let word = cut..<out[j].range.upperBound
                        let joined = (i + 1...j).allSatisfy { out[$0].range.lowerBound == out[$0 - 1].range.upperBound }
                        if joined, word.count >= 3, word.count <= dict.maxWordLength, word.allSatisfy({ isCJK(passage[$0]) }),
                           dict.contains(String(passage[word])) {
                            out.replaceSubrange(i...j, with: [Cut(range: head, by: .resplit), Cut(range: word, by: .resplit)])
                            done = true
                        }
                        j -= 1
                    }
                }
            }
            i += done ? 2 : 1
        }
        return out
    }

    /// LONGYAN_NO_RESPLIT=1 keeps the tokenizer's cuts, for comparison.
    private static let noResplit = ProcessInfo.processInfo.environment["LONGYAN_NO_RESPLIT"] == "1"

    /// The tokenizer cuts words it doesn't know (new slang like 躺平, 摸鱼, 破防) into single
    /// characters; join two neighbouring single characters that make a dictionary word.
    private static func rejoinSingles(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        func joinable(_ i: Int) -> Bool {
            guard i + 1 < pieces.count else { return false }
            let a = pieces[i].range, b = pieces[i + 1].range
            return a.count == 1 && b.count == 1 && b.lowerBound == a.upperBound && isCJK(passage[a.lowerBound])
                && !noJoinFirst.contains(passage[a.lowerBound]) && !noJoinSecond.contains(passage[b.lowerBound])
                && dict.contains(String(passage[a.lowerBound..<b.upperBound]))
        }
        var out: [Cut] = []
        var i = 0
        while i < pieces.count {
            let a = pieces[i]
            // When the second character also starts a pair, that pair wins: 另|一个, not 另一|个.
            if joinable(i), !joinable(i + 1) {
                out.append(Cut(range: a.range.lowerBound..<pieces[i + 1].range.upperBound, by: .rejoin))
                i += 2
            } else {
                out.append(a)
                i += 1
            }
        }
        return out
    }

    /// L0: the platform tokenizer's words for `range`, as character offsets into the passage.
    /// It sees only that stretch of text, and may leave characters out.
    private static func tokenizer(_ range: Range<Int>, in passage: [Character]) -> [Range<Int>] {
        let text = String(passage[range])
        let starts = Array(text.indices)
        return Platform.wordBreaker.words(in: text, script: chineseScript(of: text)).map {
            let o = offsets($0, starts: starts)
            return (o.lowerBound + range.lowerBound)..<(o.upperBound + range.lowerBound)
        }
    }

    /// L1: the tokenizer's words for `range`, with what it doesn't know split by longest match.
    /// It can stop early (at U+FE0F, U+FEFF, control characters: one ❤️ would lose the rest),
    /// so a stretch it leaves out is tokenized again from its first Chinese character, and
    /// split by longest match only if that gets no further.
    private static func cover(_ range: Range<Int>, in passage: [Character], dict: CEDict) -> [Cut] {
        var pieces: [Cut] = []
        func add(_ piece: Range<Int>) {
            guard !piece.isEmpty else { return }
            if !piece.contains(where: { isCJK(passage[$0]) }) || dict.contains(String(passage[piece])) {
                pieces.append(Cut(range: piece, by: .tokenizer))
            } else {
                pieces += longestMatch(piece, in: passage, dict: dict)
            }
        }
        // Only Chinese in a stretch it left out matters: spaces and punctuation it always skips.
        func fill(_ gap: Range<Int>) {
            guard let first = gap.first(where: { isCJK(passage[$0]) }) else { return }
            if first > gap.lowerBound { pieces += cover(first..<gap.upperBound, in: passage, dict: dict); return }
            pieces += longestMatch(gap, in: passage, dict: dict).filter { p in
                p.range.contains { isCJK(passage[$0]) || passage[$0].isLetter || passage[$0].isNumber }
            }
        }
        var covered = range.lowerBound
        for token in tokenizer(range, in: passage) {
            let a = max(token.lowerBound, covered), b = token.upperBound
            guard a < b else { continue }
            fill(covered..<a)
            add(a..<b)
            covered = b
        }
        fill(covered..<range.upperBound)
        return pieces
    }

    /// Character offsets of a tokenizer range, `starts` being the text's character indices. A
    /// range that ends inside a character (a Han character before U+FE0F) takes all of it.
    /// A binary search, so a long text isn't counted from its start for every word.
    static func offsets(_ r: Range<String.Index>, starts: [String.Index]) -> Range<Int> {
        func count(_ include: (String.Index) -> Bool) -> Int {
            var lo = 0, hi = starts.count
            while lo < hi { let m = (lo + hi) / 2; if include(starts[m]) { lo = m + 1 } else { hi = m } }
            return lo
        }
        let a = max(0, count { $0 <= r.lowerBound } - 1)
        let b = count { $0 < r.upperBound }
        return a..<max(a, b)
    }

    private static func longestMatch(_ piece: Range<Int>, in passage: [Character], dict: CEDict) -> [Cut] {
        var out: [Cut] = []
        var start = piece.lowerBound
        while start < piece.upperBound {
            var len = min(dict.maxWordLength, piece.upperBound - start)
            while len > 1, !dict.contains(String(passage[start..<(start + len)])) { len -= 1 }
            out.append(Cut(range: start..<(start + len), by: .dictionary))
            start += len
        }
        return out
    }

    /// Widens a selection that cuts a word in half (电商平【台大促时】, 职介部门或【子公】司) out to
    /// the whole word. The edges are judged by segmenting the text around them, so a word is
    /// split the way it reads in its sentence. An edge stays put when the stretch would take in
    /// a grammar character (把【门】 is 把 + 门, not 把门; 这【时候】 isn't 这时|候), or move more
    /// than `maxStretch` characters. (Checking whether the selection already starts on a word
    /// can't work: the fragment is often a word itself, as 台大 is in 平【台大】促.) Single characters are left alone: picking one is usually on purpose.
    static func wholeWords(_ range: Range<Int>, in passage: [Character], dict: CEDict, maxStretch: Int = 3) -> Range<Int> {
        guard range.count >= 2 else { return range }
        let reach = dict.maxWordLength
        let lo = max(0, range.lowerBound - reach), hi = min(passage.count, range.upperBound + reach)
        return split(passage, window: lo..<hi, dict: dict).snap(range, maxStretch: maxStretch)
    }

    /// The longer word a single character belongs to in its sentence (彻 in 彻底, 务 in 财务),
    /// split the way a phrase card splits it; nil when the character stands on its own. A word
    /// the tokenizer glued onto 把 or 被 (把门 in 把门的合页撬歪) doesn't count; other grammar
    /// characters are part of real words here (过失, 地址, 吃不准).
    static func enclosingWord(of range: Range<Int>, in passage: [Character], dict: CEDict) -> Range<Int>? {
        guard range.count == 1, passage.indices.contains(range.lowerBound), isCJK(passage[range.lowerBound]) else { return nil }
        let reach = dict.maxWordLength
        let lo = max(0, range.lowerBound - reach), hi = min(passage.count, range.upperBound + reach)
        return split(passage, window: lo..<hi, dict: dict).enclosing(range)
    }

    /// The sentence a selection sits in, for its translation to read it by; nil when the
    /// selection is the whole sentence. (Adding the sentence before scored no better.)
    static func translationContext(for range: Range<Int>, in passage: [Character]) -> String? {
        let sentence = context(for: range, in: passage).sentence
        let selected = String(passage[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return sentence.count - selected.count > 1 ? sentence : nil
    }

    /// Context for a word that sits at a known range (a selection or a phrase token).
    static func context(for range: Range<Int>, in passage: [Character]) -> WordInContext {
        WordInContext(word: String(passage[range]), passage: passage, wordRange: range, alternatives: [])
    }
}

// MARK: - Tokenizer switch (measurement only)

/// LONGYAN_BREAKER=tagger|runs|chars swaps the tokenizer under the segmenter's rules, so the
/// splitter corpus (scripts/splitter-check.py) can be scored on each one on a Mac. Only the
/// command-line modes call this; the app itself always uses the system's tokenizer.
///   tagger  the Windows app's (Resources/splitter.tsv, loaded as the bridge loads it)
///   runs    none: each run of Chinese characters is one token, the dictionary rules do it all
///   chars   one character per token (what longyan-core-check runs)
package enum BreakerSwitch {
    /// Run from the repo, after the platform's own tokenizer is installed.
    package static func apply(_ name: String? = ProcessInfo.processInfo.environment["LONGYAN_BREAKER"]) {
        switch name {
        case nil, "": return
        case "tagger":
            let dir = URL(fileURLWithPath: "Resources", isDirectory: true)
            let b = TaggerWordBreaker(weights: dir.appendingPathComponent("splitter.tsv"), cedict: dir.appendingPathComponent("cedict_ts.u8"))
            guard b.isLoaded else { stop("LONGYAN_BREAKER=tagger: Resources/splitter.tsv or cedict_ts.u8 is missing (run from the repo)") }
            Platform.wordBreaker = b
        case "runs": Platform.wordBreaker = RunBreaker(base: Platform.wordBreaker, whole: true)
        case "chars": Platform.wordBreaker = RunBreaker(base: Platform.wordBreaker, whole: false)
        default: stop("LONGYAN_BREAKER must be tagger, runs or chars")
        }
    }

    /// A wrong switch must not score as the system's tokenizer.
    private static func stop(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(2)
    }
}

/// No tokenizer: each run of Chinese characters is one token (`whole`), or each character is.
/// The script still comes from the tokenizer it replaces.
private struct RunBreaker: WordBreaker {
    let base: WordBreaker
    let whole: Bool
    func script(of text: String) -> ChineseScript { base.script(of: text) }
    func words(in text: String, script: ChineseScript) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard isCJK(text[i]) else { i = text.index(after: i); continue }
            var j = text.index(after: i)
            if whole { while j < text.endIndex, isCJK(text[j]) { j = text.index(after: j) } }
            out.append(i..<j)
            i = j
        }
        return out
    }
}
