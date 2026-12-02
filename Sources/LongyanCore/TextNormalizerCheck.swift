import Foundation

/// The normaliser's test (`LongyanReader --normalize-check`, and one line of longyan-core-check
/// so every platform runs it): fixed cases for each rule, and the property the range mapping
/// must keep on random text. No dictionary and no model.
package enum TextNormalizerCheck {
    /// The lines it printed, and how many checks failed.
    package static func run() -> (report: [String], failures: Int) {
        var report: [String] = [], failures = 0
        func check(_ ok: Bool, _ what: String) {
            report.append((ok ? "ok    " : "FAIL  ") + what)
            if !ok { failures += 1 }
        }
        /// "前面【选中】后面" → the passage without the marks, and the marked range.
        func marked(_ text: String) -> (passage: [Character], range: Range<Int>) {
            var passage: [Character] = [], lo = 0, hi = -1
            for c in text {
                if c == "【" { lo = passage.count } else if c == "】" { hi = passage.count } else { passage.append(c) }
            }
            return (passage, hi < 0 ? 0..<passage.count : lo..<hi)
        }
        func clean(_ text: String, _ origin: ReadOrigin.Source = .focused) -> CleanText {
            let m = marked(text)
            return TextNormalizer.normalize(m.passage, range: m.range, origin: origin)
        }
        func selected(_ t: CleanText) -> String { String(t.passage[t.range]) }
        /// A fixed case: what is selected after cleaning, and the passage when it is given.
        func expect(_ text: String, _ want: String, passage: String? = nil, origin: ReadOrigin.Source = .focused, _ what: String) {
            let t = clean(text, origin)
            let ok = selected(t) == want && (passage == nil || String(t.passage) == passage)
            check(ok, what + (ok ? "" : " (got “\(selected(t))” in “\(String(t.passage))”)"))
        }

        // 1. Line wraps and the trim: the two rules every selection has had (Selection.swift before 1.2).
        expect("【是跟着师\n父看看学学】", "是跟着师父看看学学", "a line break inside a word is removed")
        expect("前面的话。【跟着师\n父学，】后面", "跟着师父学", passage: "前面的话。跟着师父学，后面", "the selection stays on the same words after unwrapping")
        expect("【第一段。\n\n第二段。】", "第一段。\n\n第二段", "a blank line stays a paragraph break")
        expect("【今天天气\r\n很好】", "今天天气很好", "a Windows line break is one break")
        expect("他跟着师 \n 【父】学了三年。", "父", passage: "他跟着师父学了三年。", "spaces around a removed break go with it")
        expect("the first line\n【second】 line", "second", passage: "the first line\nsecond line", "a break between two lines of English stays")
        expect("，【，研究生。】", "研究生", passage: "，，研究生。", "the range moves in past punctuation and nothing is deleted")
        expect("【2023年】", "2023年", "digits stay in the selection")
        expect("【。，！】", "", "a selection of punctuation is empty")
        expect("他跟着师【\n】父", "", passage: "他跟着师父", "a selection of only the break is empty")
        expect("【他跟着师\n】　　父学了三年。", "他跟着师", passage: "他跟着师父学了三年。", "a selection that ends inside a removed break keeps its words")
        expect("他跟着师\n　【　父学】了三年。", "父学", passage: "他跟着师父学了三年。", "a selection that starts inside a removed break starts at the next word")

        // 2. A pointed character (an empty range) lands on the same character.
        let pointed = TextNormalizer.normalize(Array("他跟着师\n父学了三年。"), range: 5..<5, origin: .pointer)
        check(pointed.range == 4..<4 && pointed.passage[4] == "父", "a pointed character after a removed break is still the one pointed at")
        let onBreak = TextNormalizer.normalize(Array("他跟着师\n父学了三年。"), range: 4..<4, origin: .pointer)
        check(onBreak.range == 4..<4, "pointing at a removed break lands on the next character")
        let atEnd = TextNormalizer.normalize(Array("师\n父"), range: 3..<3, origin: .pointer)
        check(atEnd.range == 2..<2, "pointing past the end stays past the end")

        // 3. The property, on random text: Chinese, Latin, punctuation and what the rules remove,
        // with a random selection (one in six is a pointed character).
        var seed: UInt64 = 0x1A2B3C4D5E6F7788
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        let ordinary: [Character] = Array("我们的经济发展很快跟着师父学了三年研究生命起源abcXYZ12，。！？“”《》()-")
        let removable: [Character] = ["\n", "\n", "\n", " ", " ", "\r\n", "\t", "\u{3000}"]
        var wrongOld = 0, oldLost = 0, wrongSource = 0, wrongLost = 0, wrongAlone = 0, wrongTwice = 0, trials = 0
        var firstFailure: String?
        for _ in 0..<4000 {
            let length = 1 + next(24)
            let passage: [Character] = (0..<length).map { _ in next(3) == 0 ? removable[next(removable.count)] : ordinary[next(ordinary.count)] }
            let a = next(length + 1), b = next(6) == 0 ? a : next(length + 1)
            let range = min(a, b)..<max(a, b)
            let t = TextNormalizer.normalize(passage, range: range, origin: .focused)
            trials += 1
            var failed: [String] = []
            // The rules as they were written before the normaliser, tracking the range by hand.
            let old = OldRules.trimmed(passage, range)
            // (An empty selection has no place: the old rules left one after a kept break, not in it.)
            if old.passage != t.passage || (old.range != t.range && !(old.range.isEmpty && t.range.isEmpty)) {
                // The old rules never set an end that fell inside a removed break (师⏎|　父, after the
                // break and before the next line's indent): the start went to the passage's start,
                // the end to 0. Those are counted apart; anything else is a difference.
                let kept = Set(t.source)
                let insideRemoved = [range.lowerBound, range.upperBound].contains { $0 > 0 && $0 < passage.count && !kept.contains($0 - 1) && !kept.contains($0) }
                if old.passage == t.passage, insideRemoved { oldLost += 1 } else { wrongOld += 1; failed.append("old rules") }
            }
            // Mapped back, every selected character is one the reader selected, unchanged.
            if !t.range.allSatisfy({ range.contains(t.source[$0]) && passage[t.source[$0]] == t.passage[$0] }) { wrongSource += 1; failed.append("source") }
            // No selected word character is lost.
            func word(_ c: Character) -> Bool { isCJK(c) || c.isLetter || c.isNumber }
            if passage[range].filter(word) != t.passage[t.range].filter(word) { wrongLost += 1; failed.append("lost") }
            // The same as cleaning the selected text on its own.
            let alone = TextNormalizer.normalize(Array(passage[range]), range: 0..<range.count, origin: .focused)
            if alone.passage[alone.range] != t.passage[t.range] { wrongAlone += 1; failed.append("alone") }
            // Cleaning what is already clean changes nothing.
            let twice = TextNormalizer.normalize(t.passage, range: t.range, origin: .focused)
            if twice.passage != t.passage || twice.range != t.range { wrongTwice += 1; failed.append("twice") }
            if !failed.isEmpty, firstFailure == nil {
                firstFailure = "\(failed.joined(separator: ", ")): \(String(passage).debugDescription) \(range) → \(String(t.passage).debugDescription) \(t.range), before \(old.range)"
            }
        }
        check(wrongOld == 0, "the same passage and range as the rules had before, on \(trials) random texts (\(wrongOld) differ; \(oldLost) more where the old rules lost an end inside a removed break)")
        check(wrongSource == 0, "every selected character maps back to one the reader selected (\(wrongSource) wrong)")
        check(wrongLost == 0, "no selected character, letter or digit is lost (\(wrongLost) wrong)")
        check(wrongAlone == 0, "the selection reads the same as when cleaned on its own (\(wrongAlone) wrong)")
        check(wrongTwice == 0, "cleaning clean text changes nothing (\(wrongTwice) wrong)")
        if let firstFailure { report.append("      first: " + firstFailure) }
        return (report, failures)
    }
}

/// `Selection.trimmed()` and `unwrapped()` as they were before the normaliser (release-1.2 at
/// fd5c15f, Selection.swift), kept only to compare with.
private enum OldRules {
    static func trimmed(_ passage: [Character], _ range: Range<Int>) -> (passage: [Character], range: Range<Int>) {
        let s = unwrapped(passage, range)
        var lo = s.range.lowerBound, hi = s.range.upperBound
        func keep(_ c: Character) -> Bool { isCJK(c) || c.isLetter || c.isNumber }
        while lo < hi, !keep(s.passage[lo]) { lo += 1 }
        while hi > lo, !keep(s.passage[hi - 1]) { hi -= 1 }
        return (s.passage, lo..<hi)
    }

    static func unwrapped(_ passage: [Character], _ range: Range<Int>) -> (passage: [Character], range: Range<Int>) {
        var out: [Character] = []
        var lo = 0, hi = 0
        var i = 0
        while i <= passage.count {
            if i == range.lowerBound { lo = out.count }
            if i == range.upperBound { hi = out.count }
            guard i < passage.count else { break }
            guard passage[i].isNewline else { out.append(passage[i]); i += 1; continue }
            var end = i
            var breaks = 0
            while end < passage.count, passage[end].isWhitespace {
                if passage[end].isNewline { breaks += 1 }
                end += 1
            }
            var kept = out.count
            while kept > 0, out[kept - 1].isWhitespace { kept -= 1 }
            let prev = kept > 0 ? out[kept - 1] : nil, next = end < passage.count ? passage[end] : nil
            guard breaks == 1, let prev, let next, !prev.isASCII || !next.isASCII else {
                out.append(contentsOf: passage[i..<end])
                for j in i...end where j == range.lowerBound || j == range.upperBound {
                    if j == range.lowerBound { lo = out.count }
                    if j == range.upperBound { hi = out.count }
                }
                i = end
                continue
            }
            out.removeSubrange(kept...)
            if range.lowerBound >= kept, range.lowerBound <= end { lo = min(lo, kept) }
            if range.upperBound >= kept, range.upperBound <= end { hi = min(hi, kept) }
            i = end
        }
        // As `Selection.init` clamped it.
        let a = min(max(0, lo), out.count)
        return (out, a..<min(max(a, max(lo, hi)), out.count))
    }
}
