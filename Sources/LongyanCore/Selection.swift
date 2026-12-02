import Foundation

/// Text the user highlighted, with the text around it when the app exposes it.
package struct Selection {
    package let passage: [Character]
    package let range: Range<Int>          // the selection, as character offsets into passage;
                                           // empty: the word at range.lowerBound (the pointer)
    package let bounds: CGRect?            // selection on screen, CoreGraphics space (top-left origin)
    /// Where the text came from, how much came with it, and the app it was read in.
    package let origin: ReadOrigin

    /// The range is clamped to the passage: apps report selections in UTF-16 units, and an
    /// edge inside a character (CRLF, an emoji sequence) leaves fewer characters than counted.
    package init(passage: [Character], range: Range<Int>, bounds: CGRect?, origin: ReadOrigin) {
        let lo = min(max(0, range.lowerBound), passage.count)
        self.passage = passage
        self.range = lo..<min(max(lo, range.upperBound), passage.count)
        self.bounds = bounds; self.origin = origin
    }

    /// Text from `source` with the context that source gives, for tools, demos and tests.
    package init(passage: [Character], range: Range<Int>, bounds: CGRect?, source: ReadOrigin.Source, appName: String?) {
        self.init(passage: passage, range: range, bounds: bounds, origin: ReadOrigin(source: source, app: appName))
    }

    package var text: String { String(passage[range]) }

    package func withoutBounds() -> Selection {
        Selection(passage: passage, range: range, bounds: nil, origin: origin)
    }
    /// The same text, asked for by `trigger`.
    package func triggered(by trigger: ReadOrigin.Trigger) -> Selection {
        var o = origin
        o.trigger = trigger
        return Selection(passage: passage, range: range, bounds: bounds, origin: o)
    }
    package var hasChinese: Bool { passage[range].contains(where: isCJK) }

    /// The selection widened to whole words, so a sloppy drag (平【台大促】) reads as 平台大促.
    package func wholeWords(dict: CEDict) -> Selection {
        let r = Segmenter.wholeWords(range, in: passage, dict: dict)
        return r == range ? self : Selection(passage: passage, range: r, bounds: bounds, origin: origin)
    }
}

package extension Selection {
    /// One dictionary word (or a single character) gets the word card; anything longer gets
    /// the phrase card.
    func isOneWord(dict: CEDict) -> Bool {
        text.count == 1 || (text.allSatisfy(isCJK) && dict.contains(text))
    }

    /// Whether the selection is all there is: copied text (the ⌘C fallback), or a word that was
    /// the whole text, as in a one-word chat message. No sentence around it either way.
    package var isAlone: Bool {
        !passage.indices.contains { !range.contains($0) && (isCJK(passage[$0]) || passage[$0].isLetter) }
    }
}
