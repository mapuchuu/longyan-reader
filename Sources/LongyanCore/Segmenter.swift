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
        let s = Segmenter.sentence(holding: wordRange, in: passage)
        return s.lowerBound..<(s.upperBound < passage.count ? s.upperBound + 1 : s.upperBound)   // keep the closing punctuation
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
    /// The word a click on the character at `index` opens: the piece of the split under it, or
    /// the phrase-card row it is part of (`Split.target`). It has no rules of its own, so a click
    /// and a phrase card never disagree.
    package static func word(at index: Int, in passage: [Character], dict: CEDict) -> WordInContext? {
        guard passage.indices.contains(index) else { return nil }
        // A letter or digit opens a word only as part of one with Chinese in it: the U of U盘.
        guard let chosen = split(passage, around: index..<(index + 1), dict: dict).target(at: index)
                ?? (isCJK(passage[index]) ? index..<(index + 1) : nil) else { return nil }
        let word = String(passage[chosen])
        return WordInContext(word: word, passage: passage, wordRange: chosen, alternatives: alternatives(to: word, at: index, in: passage, dict: dict))
    }

    /// Up to four other dictionary words that cover `index`, longest first: a card lists them
    /// under "Other words here". They play no part in choosing the word.
    private static func alternatives(to word: String, at index: Int, in passage: [Character], dict: CEDict) -> [String] {
        guard isCJK(passage[index]) else { return [] }
        var covering: [Range<Int>] = []
        let maxLen = min(dict.maxWordLength, 12)
        // Only all-Chinese words count: they lie inside the run of Chinese around `index`.
        var lo = index, hi = index + 1
        while lo > 0, index - lo < maxLen - 1, isCJK(passage[lo - 1]) { lo -= 1 }
        while hi < passage.count, hi - index < maxLen, isCJK(passage[hi]) { hi += 1 }
        for start in lo...index {
            for len in stride(from: min(maxLen, hi - start), through: 1, by: -1) where start + len > index {
                let r = start..<(start + len)
                if dict.contains(String(passage[r])) { covering.append(r) }
            }
        }
        covering.sort { $0.count != $1.count ? $0.count > $1.count : $0.lowerBound < $1.lowerBound }
        var unique: [String] = []
        for a in covering.map({ String(passage[$0]) }) where a != word && !unique.contains(a) { unique.append(a) }
        return Array(unique.prefix(4))
    }

    /// Where the sentence holding `range` starts and ends, short of its closing punctuation;
    /// at most 160 characters each way.
    static func sentence(holding range: Range<Int>, in passage: [Character]) -> Range<Int> {
        let stops: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "\n", "\r\n", "\r", "\u{2029}"]
        var lo = range.lowerBound, hi = range.upperBound
        while lo > 0, !stops.contains(passage[lo - 1]), range.lowerBound - lo < 160 { lo -= 1 }
        while hi < passage.count, !stops.contains(passage[hi]), hi - range.upperBound < 160 { hi += 1 }
        return lo..<hi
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
//   L2  repairs     `repairs`, in order: each takes the pieces and gives back pieces. The
//                   lists they read are data (Resources/splitter-rules.tsv)
//   L3  merge       neighbouring pieces that make a dictionary word of 3+ become one unit
//
// L1 to L3 are our rules and are the same on every platform.

package extension Segmenter {
    /// The one split everything reads: a click, a phrase card's rows, the snap and "part of" all
    /// split the same window around `range` (the selection, or the pointed character), so they
    /// cannot disagree about a word.
    static func split(_ passage: [Character], around range: Range<Int>, dict: CEDict) -> Split {
        split(passage, window: window(around: range, in: passage), dict: dict)
    }

    /// The stretch that is split for `range`: the sentences that hold it, and at least 40
    /// characters each way, so the tokenizer has the context it reads and enough text to tell
    /// simplified from traditional.
    static func window(around range: Range<Int>, in passage: [Character]) -> Range<Int> {
        let range = range.clamped(to: 0..<passage.count)
        let s = sentence(holding: range, in: passage)
        return min(s.lowerBound, max(0, range.lowerBound - 40))..<max(s.upperBound, min(passage.count, range.upperBound + 40))
    }

    /// Splits `window` of the passage. Uses the system tokenizer for boundaries, splits tokens
    /// the dictionary doesn't know by longest match, then merges tokens that together form a
    /// longer dictionary word (有/意思 → 有意思, idioms). The tokenizer reads context, so the
    /// same characters can come out differently in another window: callers use `split(_:around:)`.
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

    /// The rows of a phrase card for the selected range: the units of the split inside it.
    /// Where the selection cuts a word (the snap leaves 把【门的合页】 alone), the pieces inside
    /// it stand and a piece it cuts is split again on its own. The repairs then run once more,
    /// so what is left of the cut piece can join its neighbour: the sentence has 这时|候, and
    /// 这【时候】 is 时候, not 时 and 候.
    static func phrase(_ range: Range<Int>, in passage: [Character], dict: CEDict) -> [PhraseToken] {
        let whole = split(passage, around: range, dict: dict)
        func inside(_ r: Range<Int>) -> Bool { range.lowerBound <= r.lowerBound && r.upperBound <= range.upperBound }
        if whole.units.allSatisfy({ inside($0) || !$0.overlaps(range) }) { return whole.rows(in: range) }
        var cuts: [Cut] = []
        var recut = false
        for piece in whole.pieces where piece.range.overlaps(range) {
            if inside(piece.range) { cuts.append(Cut(range: piece.range, by: piece.by)); continue }
            cuts += split(passage, window: piece.range.clamped(to: range), dict: dict).pieces.map { Cut(range: $0.range, by: $0.by) }
            recut = true
        }
        if recut { for repair in repairs { cuts = repair(cuts, passage, dict) } }
        return Split(passage: passage, window: range, pieces: [], units: merge(cuts, in: passage, dict: dict)).rows(in: range)
    }

    /// A piece while it is being made: its range and the layer that made it.
    private struct Cut {
        var range: Range<Int>
        var by: Split.Rule
    }

    /// L2, in the order the rules run.
    private static let repairs: [@Sendable ([Cut], [Character], CEDict) -> [Cut]] = [
        { joinMixed($0, in: $1, dict: $2) },
        { splitNumberFromTime($0, in: $1, dict: $2) },
        { resplitStraddled($0, in: $1, dict: $2) },
        { resplitAdverbs($0, in: $1, dict: $2) },
        { rejoinSingles($0, in: $1, dict: $2) },
        { resplitZhongXue($0, in: $1, dict: $2) },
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
                   dict.contains(String(passage[candidate])),
                   !SplitterRules.shared.neverJoins(candidate, in: passage, dict: dict) { best = j }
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
    private static let pronouns: Set<Character> = ["我", "你", "他", "她", "它"]
    private static let noJoinFirst: Set<Character> = leadingAdverbs.union(pronouns).union(["的", "得", "地", "了", "把", "被"])
    private static let noJoinSecond: Set<Character> = ["的", "得", "地", "了", "不"]
    /// Verbs that are one word with their 得 (他长得很高, 变得越来越冷), simplified. Most pairs
    /// that end in 得 are a verb and its particle, and the dictionary's entry for the pair means
    /// something else (去得 "can go", 要得 "fine", 见得 "to seem").
    private static let joinedWithDe: Set<String> = ["长得", "变得", "懒得", "害得"]

    /// Letters and digits. The tokenizers cut a digit from a letter and both from Chinese
    /// (3|D, U|盘, 卡拉|OK). A run of them that touches is one piece (3D, iPhone16), and such a
    /// piece joins its neighbours when together they are one dictionary word: U盘, B站, 4S店,
    /// 打call, 3D打印机. The longest word wins, and it starts and ends where pieces do.
    private static func joinMixed(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        func chinese(_ r: Range<Int>) -> Bool { r.contains { isCJK(passage[$0]) } }
        guard pieces.contains(where: { !chinese($0.range) }) else { return pieces }
        var runs: [Cut] = []
        for p in pieces {
            if let last = runs.last, last.range.upperBound == p.range.lowerBound, !chinese(last.range), !chinese(p.range) {
                runs[runs.count - 1] = Cut(range: last.range.lowerBound..<p.range.upperBound, by: .mixed)
            } else {
                runs.append(p)
            }
        }
        var out: [Cut] = []
        var i = 0
        while i < runs.count {
            var best = i
            var j = i + 1
            while j < runs.count, runs[j].range.lowerBound == runs[j - 1].range.upperBound,
                  runs[j].range.upperBound - runs[i].range.lowerBound <= dict.maxWordLength {
                let word = runs[i].range.lowerBound..<runs[j].range.upperBound
                if chinese(word), (i...j).contains(where: { !chinese(runs[$0].range) }), dict.contains(String(passage[word])) { best = j }
                j += 1
            }
            out.append(best == i ? runs[i] : Cut(range: runs[i].range.lowerBound..<runs[best].range.upperBound, by: .mixed))
            i = best + 1
        }
        return out
    }

    /// A number glued onto the first character of a time word: 十分|钟 → 十|分钟 (十分 is "very",
    /// 三分 "somewhat"), 四十分|钟 → 四十|分钟. And 分|钟 → 分钟, before anything else can take
    /// the 分. The time words are the `time` lines of splitter-rules.tsv.
    private static func splitNumberFromTime(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        let rules = SplitterRules.shared
        guard !rules.times.isEmpty else { return pieces }
        var out: [Cut] = []
        var i = 0
        while i < pieces.count {
            let p = pieces[i].range
            if i + 1 < pieces.count, case let q = pieces[i + 1].range, q.count == 1, q.lowerBound == p.upperBound,
               p.allSatisfy({ isCJK(passage[$0]) }),
               rules.times.contains(dict.simplified(String(passage[(p.upperBound - 1)..<q.upperBound]))),
               p.dropLast().allSatisfy({ rules.numerals.contains(passage[$0]) }) {
                let number = p.lowerBound..<(p.upperBound - 1)
                if number.count == 1 || (number.count > 1 && dict.contains(String(passage[number]))) {
                    out.append(Cut(range: number, by: .number))
                } else if !number.isEmpty {
                    out += longestMatch(number, in: passage, dict: dict)
                }
                out.append(Cut(range: (p.upperBound - 1)..<q.upperBound, by: .number))
                i += 2
            } else {
                out.append(pieces[i])
                i += 1
            }
        }
        return out
    }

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

    /// A|BC|D → A|BCD: a dictionary word of 3+ characters starts inside a token and ends on a
    /// token boundary, so the token is cut there. The tokenizer reads context a dictionary match
    /// can't, so its cut stands unless one of two things says it went wrong:
    ///   - what follows the token is lone characters, and with its tail they make a name. The
    ///     tokenizer didn't know the name: 有加|拿|大 → 有|加拿大 (issue #5).
    ///   - the token is a pronoun glued onto the next character: 我等|一下 → 我|等一下.
    /// Any longer word used to do. That broke more than it fixed: 还有|一些 → 还|有一些,
    /// 没有|编制 → 没|有编制, 弹性|工作|制 → 弹|性工作|制.
    private static func resplitStraddled(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        var out = pieces
        if noResplit { return out }
        var i = 0
        while i + 1 < out.count {
            let p = out[i].range
            var done = false
            if p.count >= 2 {
                let pronoun = pronouns.contains(passage[p.lowerBound])
                // The last token a word that starts inside `p` could end on: joined on, in reach,
                // and a lone character unless `p` starts with a pronoun.
                var last = i
                while last + 1 < out.count, out[last + 1].range.lowerBound == out[last].range.upperBound,
                      out[last + 1].range.upperBound - p.lowerBound - 1 <= dict.maxWordLength,
                      pronoun || out[last + 1].range.count == 1 { last += 1 }
                for cut in (p.lowerBound + 1)..<p.upperBound where !done {
                    let head = p.lowerBound..<cut
                    guard head.count == 1 || dict.contains(String(passage[head])) else { continue }
                    let glued = pronoun && head.count == 1
                    // The longest word from `cut` that ends where a later token ends.
                    var j = last
                    while j > i && !done {
                        let word = cut..<out[j].range.upperBound
                        if word.count >= 3, word.count <= dict.maxWordLength, word.allSatisfy({ isCJK(passage[$0]) }),
                           dict.contains(String(passage[word])),
                           glued || ((i + 1...j).allSatisfy { out[$0].range.count == 1 }
                                     && dict.entries(for: String(passage[word])).allSatisfy(\.isProperNoun)) {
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
        let rules = SplitterRules.shared
        /// The piece before `i` is a number that `i` follows directly: 两 in 两|个|人, 二十 in 二十|个.
        func afterNumber(_ i: Int) -> Bool {
            guard i > 0, case let n = pieces[i - 1].range, n.upperBound == pieces[i].range.lowerBound else { return false }
            return n.allSatisfy { rules.numerals.contains(passage[$0]) || passage[$0].isNumber }
        }
        func joinable(_ i: Int) -> Bool {
            guard i + 1 < pieces.count else { return false }
            let a = pieces[i].range, b = pieces[i + 1].range
            guard a.count == 1, b.count == 1, b.lowerBound == a.upperBound, isCJK(passage[a.lowerBound]),
                  !noJoinFirst.contains(passage[a.lowerBound]) else { return false }
            let pair = String(passage[a.lowerBound..<b.upperBound])
            guard dict.contains(pair) else { return false }
            // The tokenizer cut these on purpose, and the joined word means something else.
            if rules.neverJoins(a.lowerBound..<b.upperBound, in: passage, dict: dict) { return false }
            // A measure word after a number is one: 两|个|人 has no 个人.
            if rules.measures.contains(passage[a.lowerBound]), afterNumber(i) { return false }
            return !noJoinSecond.contains(passage[b.lowerBound]) || joinedWithDe.contains(dict.simplified(pair))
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

    /// 中学|到 → 中|学到 when the 中 closes a 从…中 or 在…中: 我从这本小说中学到了很多 is
    /// "learned from this novel", not "middle school". Both tokenizers give 中学 there. It fires
    /// only when all of these hold, so 中学 "middle school" stays:
    ///   - the piece after 中学 is 到, 会, 习 or 得 alone; 学 joins it where that is a word
    ///     (学到, 学会, 学习), and 得 stays apart (从实践中|学|得很快)
    ///   - 从, 在, 由 or 于 stands alone earlier in the same clause, with something between it
    ///     and 中: 在中学学到的东西 is the school
    ///   - the character before 中学 doesn't make it the school: 上中学, 读完中学, 这所中学, 我的中学,
    ///     第一中学, 一中. Not 县, 市 or 验: 在实验中学到 and 在城市中学到 are far more often 中 | 学到
    ///   - after 到 comes 了, 的 or how much: 从北京中学到人大附中 is from one school to another
    private static func resplitZhongXue(_ pieces: [Cut], in passage: [Character], dict: CEDict) -> [Cut] {
        let next: Set<Character> = ["到", "会", "會", "习", "習", "得"]
        let openers: Set<Character> = ["从", "從", "在", "由", "于", "於"]
        let school: Set<Character> = Set("上读讀念完初高所个個的这這那该該" + "一二三四五六七八九十第")
        var out = pieces
        var i = 1
        while i + 1 < out.count {
            let zx = out[i].range, after = out[i + 1].range
            guard zx.count == 2, dict.simplified(String(passage[zx])) == "中学", after.count == 1,
                  after.lowerBound == zx.upperBound, next.contains(passage[after.lowerBound]),
                  !school.contains(passage[zx.lowerBound - 1]) else { i += 1; continue }
            // 从A中学到B is often "from A school to B": after 到 only 了, 的 or how much was learned.
            if passage[after.lowerBound] == "到" {
                guard i + 2 < out.count, out[i + 2].range.lowerBound == after.upperBound,
                      "了的很".contains(passage[out[i + 2].range.lowerBound])
                      || ["不少", "许多", "許多"].contains(String(passage[out[i + 2].range])) else { i += 1; continue }
            }
            // An opener earlier in the clause: the pieces back to it touch and are all Chinese.
            var j = i - 1, framed = false
            while j >= 0, out[j].range.upperBound == out[j + 1].range.lowerBound,
                  out[j].range.allSatisfy({ isCJK(passage[$0]) }) {
                if j < i - 1, out[j].range.count == 1, openers.contains(passage[out[j].range.lowerBound]) { framed = true; break }
                j -= 1
            }
            if framed {
                let xue = (zx.lowerBound + 1)..<after.upperBound
                let rest = dict.contains(String(passage[xue])) ? [Cut(range: xue, by: .frame)]
                    : [Cut(range: xue.lowerBound..<(xue.lowerBound + 1), by: .frame), out[i + 1]]   // 学|得
                out.replaceSubrange(i...(i + 1), with: [Cut(range: zx.lowerBound..<(zx.lowerBound + 1), by: .frame)] + rest)
            }
            i += 1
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
                pieces += bestSplit(piece, in: passage, dict: dict)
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

    /// A token the dictionary lacks, split into dictionary words: the split with the fewest lone
    /// characters, then the fewest pieces, then the commonest words (小|姑娘, not 小姑|娘;
    /// 这|时候, not 这时|候). Longest match unless another split is strictly better, and always
    /// for a token with a number in it (第二十五).
    private static func bestSplit(_ piece: Range<Int>, in passage: [Character], dict: CEDict) -> [Cut] {
        let greedy = longestMatch(piece, in: passage, dict: dict)
        let rules = SplitterRules.shared
        guard !rules.rank.isEmpty, greedy.count > 1, piece.count <= 12, piece.allSatisfy({ isCJK(passage[$0]) }),
              piece.filter({ rules.numerals.contains(passage[$0]) }).count < 2 else { return greedy }
        func cost(_ r: Range<Int>) -> (Int, Int, Int) {
            r.count == 1 ? (1, 1, 0) : (0, 1, rules.rank[dict.simplified(String(passage[r]))] ?? rules.unranked)
        }
        func total(_ parts: [Range<Int>]) -> (Int, Int, Int) {
            parts.reduce((0, 0, 0)) { let c = cost($1); return ($0.0 + c.0, $0.1 + c.1, $0.2 + c.2) }
        }
        // best[n]: the cheapest split of the first n characters.
        let base = piece.lowerBound
        var best: [(cost: (Int, Int, Int), parts: [Range<Int>])?] = Array(repeating: nil, count: piece.count + 1)
        best[0] = ((0, 0, 0), [])
        for end in 1...piece.count {
            for start in max(0, end - dict.maxWordLength)..<end {
                guard let before = best[start] else { continue }
                let r = (base + start)..<(base + end)
                guard r.count == 1 || dict.contains(String(passage[r])) else { continue }
                let c = cost(r), sum = (before.cost.0 + c.0, before.cost.1 + c.1, before.cost.2 + c.2)
                if best[end] == nil || sum < best[end]!.cost { best[end] = (sum, before.parts + [r]) }
            }
        }
        guard let found = best[piece.count], found.cost < total(greedy.map(\.range)) else { return greedy }
        return found.parts.map { Cut(range: $0, by: .dictionary) }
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
        return split(passage, around: range, dict: dict).snap(range, maxStretch: maxStretch)
    }

    /// The longer word a single character belongs to in its sentence (彻 in 彻底, 务 in 财务),
    /// split the way a phrase card splits it; nil when the character stands on its own. A word
    /// the tokenizer glued onto 把 or 被 (把门 in 把门的合页撬歪) doesn't count; other grammar
    /// characters are part of real words here (过失, 地址, 吃不准).
    static func enclosingWord(of range: Range<Int>, in passage: [Character], dict: CEDict) -> Range<Int>? {
        guard range.count == 1, passage.indices.contains(range.lowerBound), isCJK(passage[range.lowerBound]) else { return nil }
        return split(passage, around: range, dict: dict).enclosing(range)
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

// MARK: - The lists the repairs read

/// Resources/splitter-rules.tsv: the words and characters the split's repairs go by, as data,
/// so a list can grow without a code change. One line each: a kind, a tab, a value.
///
///   never-join  a word that is never made by joining pieces (simplified)
///   numerals    characters that write a number
///   measures    measure words that are not joined to what follows them after a number
///   time        a time word that a number runs into (simplified)
///   latin-word  a dictionary word written in letters that gets a phrase-card row (PUA)
///
/// It also holds how common each word is (notes/frequency.txt, shipped as frequency.txt).
///
/// Every line is there because it raised a row of `scripts/evals.sh --split` on Apple's
/// tokenizer or the tagger and lowered none on either: check both before adding one.
struct SplitterRules: Sendable {
    var neverJoin: [String: Set<Character>] = [:]     // the word: the characters it is still joined after
    var numerals: Set<Character> = []
    var measures: Set<Character> = []
    var times: Set<String> = []
    var latinWords: Set<String> = []
    /// How common a word is: its place in notes/frequency.txt, 0 the commonest. Only the best
    /// split of a token the dictionary lacks reads it.
    var rank: [String: Int] = [:]
    let unranked = 30_000

    /// The app's copy, or Resources/ in the repo (and beside the Windows app). LONGYAN_SPLITTER_RULES
    /// names another file, for scoring a list with a line added or taken out.
    static let shared: SplitterRules = {
        let url = ProcessInfo.processInfo.environment["LONGYAN_SPLITTER_RULES"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.url(forResource: "splitter-rules", withExtension: "tsv")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/splitter-rules.tsv")
        var rules = parse((try? String(contentsOf: url, encoding: .utf8)) ?? "")
        // The word list ships as frequency.txt beside the other data files; in the repo it is in notes/.
        let here = FileManager.default.currentDirectoryPath
        let lists = [Bundle.main.url(forResource: "frequency", withExtension: "txt"),
                     URL(fileURLWithPath: here + "/Resources/frequency.txt"), URL(fileURLWithPath: here + "/notes/frequency.txt")]
        if let text = lists.lazy.compactMap({ $0 }).compactMap({ try? String(contentsOf: $0, encoding: .utf8) }).first {
            for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") { rules.rank[String(line)] = rules.rank.count }
        }
        return rules
    }()

    /// Whether pieces must not be joined into the word at `range`: it is a never-join word, and
    /// the character before it is not one it is still joined after (有 before 才能).
    func neverJoins(_ range: Range<Int>, in passage: [Character], dict: CEDict) -> Bool {
        guard !neverJoin.isEmpty, let after = neverJoin[dict.simplified(String(passage[range]))] else { return false }
        return range.lowerBound == 0 || !after.contains(passage[range.lowerBound - 1])
    }

    static func parse(_ text: String) -> SplitterRules {
        var rules = SplitterRules()
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let f = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count >= 2, !f[1].isEmpty else { continue }
            switch f[0] {
            case "never-join": rules.neverJoin[f[1]] = Set(f.count > 2 ? f[2] : "")
            case "numerals": rules.numerals.formUnion(f[1])
            case "measures": rules.measures.formUnion(f[1])
            case "time": rules.times.insert(f[1])
            case "latin-word": rules.latinWords.insert(f[1])
            default: break
            }
        }
        return rules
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
