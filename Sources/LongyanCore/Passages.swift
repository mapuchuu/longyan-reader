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
}
