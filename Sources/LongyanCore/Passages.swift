import Foundation

/// Finding a selection in the text read around it. String work only, so both apps' readers
/// can share it.
package enum Passages {
    /// Where `needle` appears in `hay`, the copy nearest `offset` when it appears more than once
    /// (a browser's count can be off by a character or two around line breaks).
    package static func nearest(_ needle: String, in hay: [Character], to offset: Int?) -> Int? {
        let n = Array(needle)
        guard !n.isEmpty, hay.count >= n.count else { return nil }
        var best: Int?
        for i in 0...(hay.count - n.count) where hay[i] == n[0] && Array(hay[i..<(i + n.count)]) == n {
            guard let offset else { return i }
            if best.map({ abs(i - offset) < abs($0 - offset) }) ?? true { best = i }
        }
        return best
    }

    /// Where `needle` is in `hay`, by the count of characters before it (`nearest`). Without
    /// the count (the question for it failed) only when it is there once: the first of two
    /// copies may be the wrong one (他打了我，我也打了他).
    package static func placed(_ needle: String, in hay: [Character], before offset: Int?) -> Int? {
        guard let first = nearest(needle, in: hay, to: offset) else { return nil }
        guard offset == nil else { return first }
        let rest = Array(hay[(first + 1)...])
        return nearest(needle, in: rest, to: nil) == nil ? first : nil
    }

    /// PDF text breaks lines mid-sentence. Join lines between Chinese characters without
    /// a space, and with one space otherwise.
    package static func joinLines(_ text: String) -> String {
        var out: [Character] = []
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            guard c.isNewline else { out.append(c); continue }
            let prev = out.last, next = chars[safe: i + 1]
            if let p = prev, let n = next, isCJK(p) || isCJK(n) || !p.isLetter { continue }
            if prev != " " { out.append(" ") }
        }
        return String(out)
    }

    /// Finds `needle` in `hay`, ignoring whitespace on both sides. Returns the range in `hay`.
    package static func find(_ needle: String, in hay: [Character]) -> Range<Int>? {
        let n = Array(needle.filter { !$0.isWhitespace })
        guard !n.isEmpty else { return nil }
        var kept: [Int] = []          // positions in hay of non-whitespace characters
        for (i, c) in hay.enumerated() where !c.isWhitespace { kept.append(i) }
        guard kept.count >= n.count else { return nil }
        outer: for start in 0...(kept.count - n.count) {
            for k in 0..<n.count where hay[kept[start + k]] != n[k] { continue outer }
            return kept[start]..<(kept[start + n.count - 1] + 1)
        }
        return nil
    }

    /// How many times `needle` is in `hay`, ignoring whitespace on both sides (as `find`).
    package static func copies(_ needle: String, in hay: [Character]) -> Int {
        let n = Array(needle.filter { !$0.isWhitespace })
        let h = hay.filter { !$0.isWhitespace }
        guard !n.isEmpty, h.count >= n.count else { return 0 }
        var count = 0
        for i in 0...(h.count - n.count) where h[i] == n[0] && Array(h[i..<(i + n.count)]) == n { count += 1 }
        return count
    }

    /// The copy of a selection that sits at `range` in `source` (another text that holds it,
    /// such as the paragraph under the mouse), found in one of `hays` (the pages it may be on):
    /// the stretch of `source` around it is widened, a few characters each side at a time,
    /// until the hays together have it exactly once (whitespace ignored, as `find`). Returns
    /// which hay and the selection's range in it; nil when even all of `source` is there more
    /// than once, or not at all (the texts differ around it), or the `confirm` characters of
    /// `source` beyond the context on either side don't match there as well.
    package static func locate(_ range: Range<Int>, of source: [Character], in hays: [[Character]],
                               confirm: Int = 8) -> (hay: Int, range: Range<Int>)? {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= source.count else { return nil }
        // Each hay's non-whitespace characters, and where they are in it.
        let kept: [[Int]] = hays.map { hay in hay.indices.filter { !hay[$0].isWhitespace } }
        let squashed: [[Character]] = zip(hays, kept).map { hay, k in k.map { hay[$0] } }
        let selected = source[range].filter { !$0.isWhitespace }.count
        guard selected > 0 else { return nil }
        var widen = 0
        while true {
            let lo = max(0, range.lowerBound - widen), hi = min(source.count, range.upperBound + widen)
            let n = Array(source[lo..<hi].filter { !$0.isWhitespace })
            let before = source[lo..<range.lowerBound].filter { !$0.isWhitespace }.count
            var at: [(hay: Int, start: Int)] = []
            search: for (k, h) in squashed.enumerated() where h.count >= n.count {
                for i in 0...(h.count - n.count) where h[i] == n[0] && h[i..<(i + n.count)].elementsEqual(n) {
                    at.append((k, i))
                    if at.count > 1 { break search }
                }
            }
            if at.isEmpty { return nil }
            if at.count == 1 {
                let k = at[0].hay, s = at[0].start + before
                // Found once is not enough on its own: lines that repeat a phrase (a poem, a
                // table) or columns read in another order can match a short context in the
                // wrong place. So `confirm` more characters of `source` each side (as many as
                // it has) must match there too.
                let h = squashed[k], start = at[0].start
                let left = source[..<lo].filter { !$0.isWhitespace }.suffix(confirm)
                let right = source[hi...].filter { !$0.isWhitespace }.prefix(confirm)
                guard start >= left.count, start + n.count + right.count <= h.count,
                      h[(start - left.count)..<start].elementsEqual(left),
                      h[(start + n.count)..<(start + n.count + right.count)].elementsEqual(right) else { return nil }
                return (k, kept[k][s]..<(kept[k][s + selected - 1] + 1))
            }
            if lo == 0, hi == source.count { return nil }
            widen += 4
        }
    }

    // MARK: The block that holds the sentence

    /// How far a reader climbs from a text node looking for its block, and how much of a
    /// block it keeps.
    package static let climbLevels = 8, blockLimit = 2_000

    /// Whether the climb stops at an element with this text: it has a line break, so it holds
    /// several paragraphs or rows, or it is too long to be one.
    package static func endsClimb(_ text: String) -> Bool {
        text.contains(where: \.isNewline) || text.count > blockLimit
    }

    package struct Block: Equatable {
        /// Which of the levels the passage came from.
        package var level: Int
        package var passage: [Character]
        /// The selection in `passage`.
        package var range: Range<Int>
    }

    /// The text to read a selection's sentence from, when a browser's "paragraph" at the
    /// selection is one inline text node (every Chromium app: a bold word, a link or a mention
    /// cuts the sentence there) or doesn't hold the selection at all.
    ///
    /// `levels[0]` is what the browser gave as the paragraph (the selection itself when it
    /// gave nothing). After it come the texts of the elements around the selection's start,
    /// innermost first: the text node's parent, its parent, and so on, as far as the reader
    /// climbed. `before(level)` is how many characters of that level's text come before the
    /// selection, when the reader can say; it is asked for one level only, and settles which
    /// copy is meant when the selected words appear twice.
    ///
    /// The choice: the outermost level that still has no line break. If the first level that
    /// adds anything already has line breaks, the line of it (the lines, for a selection over
    /// several) that holds the selection. A level that neither holds the selection nor adds to
    /// the paragraph is skipped: an inline wrapper. Nil when no level gives more around the
    /// selection than `levels[0]` does, and the reader keeps what it has.
    package static func block(levels: [String], selected: String, before: (Int) -> Int?) -> Block? {
        let wanted = Array(selected)
        guard !wanted.isEmpty, levels.count > 1 else { return nil }
        let paragraph = Array(levels[0])
        let paragraphHolds = nearest(selected, in: paragraph, to: nil) != nil
        var chosen: (level: Int, text: [Character])?
        for (level, text) in levels.enumerated().dropFirst() {
            let chars = Array(text)
            guard nearest(selected, in: chars, to: nil) != nil else { continue }
            if paragraphHolds, chars.count <= paragraph.count { continue }
            let ends = chars.contains(where: \.isNewline) || chars.count > blockLimit
            if !ends || chosen == nil { chosen = (level, chars) }
            if ends { break }
        }
        guard let chosen, let at = placed(selected, in: chosen.text, before: before(chosen.level)) else { return nil }

        // The line, or lines, the selection is on.
        let text = chosen.text, end = at + wanted.count
        var lo = text[..<at].lastIndex(where: \.isNewline).map { $0 + 1 } ?? 0
        var hi = text[end...].firstIndex(where: \.isNewline) ?? text.count
        // No more than the limit, the selection in the middle of it.
        if hi - lo > blockLimit {
            let room = max(0, blockLimit - wanted.count)
            lo = max(lo, at - room / 2)
            hi = min(hi, max(end, lo + blockLimit))
        }
        let passage = Array(text[lo..<hi])
        guard passage.count > (paragraphHolds ? paragraph.count : wanted.count) else { return nil }
        return Block(level: chosen.level, passage: passage, range: (at - lo)..<(end - lo))
    }
}
