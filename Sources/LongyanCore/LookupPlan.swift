import Foundation

/// What a selection opens: a word card, a phrase card, or nothing and why. The one place
/// that decides it, for every trigger on both platforms.
package enum LookupPlan {
    /// One dictionary word (or a single character). `origin.context` is settled for the card:
    /// anything but `block` means no sentence came with the word.
    case word(WordInContext, origin: ReadOrigin)
    /// Anything longer, trimmed and widened to whole words.
    case phrase(Selection)
    case refused(Refusal)

    package enum Refusal: String, Sendable {
        case noChinese, tooLong, noWordHere

        /// The hint shown in the card's place.
        package var hint: String {
            switch self {
            case .noChinese, .noWordHere: "No Chinese text in the selection"
            case .tooLong: "That's a lot of text: select a sentence or two"
            }
        }
    }

    /// Longer selections get a hint instead of a card (the selection button doesn't appear for
    /// them either): a card for a page of text would take minutes of model time.
    package static var maxSelection: Int { ModelPolicy.current.selectionLimit }

    package static func make(_ read: Selection, dict: CEDict) -> LookupPlan {
        let clean = cleaned(read, dict: dict)
        if clean.isPointed {
            guard let context = Segmenter.word(at: clean.range.lowerBound, in: clean.passage, dict: dict) else { return .refused(.noWordHere) }
            return .word(context, origin: clean.origin)
        }
        if let refusal = refusal(clean) { return .refused(refusal) }
        let selection = clean.wholeWords(dict: dict)
        guard selection.isOneWord(dict: dict) else { return .phrase(selection) }
        return .word(Segmenter.context(for: selection.range, in: selection.passage), origin: selection.wordOrigin)
    }

    /// For the eye, before the dictionary may be loaded: is this worth offering?
    package static func worth(_ read: Selection) -> Refusal? { refusal(cleaned(read), pinyinMayRemain: true) }

    /// The selection as `make` looks at it: the text cleaned (`TextNormalizer`) and the range
    /// on the same characters. This is the only call of the normaliser. Pinyin over the
    /// characters is taken out only with the dictionary to read them by (`make` has it; the
    /// eye's `worth` may come before it is loaded).
    ///
    /// One read is asked about several times (the eye's click: is it Chinese, the trace, the
    /// plan), so the last text cleaned is kept and the same text isn't cleaned again. The same
    /// read's passage is the same array, which compares at once.
    package static func cleaned(_ read: Selection, dict: CEDict? = nil) -> Selection {
        let text = lastClean.withLock { last -> CleanText in
            if let last, last.passage == read.passage, last.range == read.range, last.source == read.origin.source,
               last.readings == (dict != nil) { return last.text }
            let text = TextNormalizer.normalize(read.passage, range: read.range, origin: read.origin.source, readings: dict?.readings(of:))
            last = (read.passage, read.range, read.origin.source, dict != nil, text)
            return text
        }
        var origin = read.origin
        origin.kind = text.kind
        origin.inTitleMarks = text.inTitleMarks
        return Selection(passage: text.passage, range: text.range, bounds: read.bounds, origin: origin)
    }

    /// What language the normaliser found the text to be in; nil for text with no card. It
    /// rides on the origin the plan hands on, so the card that opens has it.
    package var kind: TextKind? { origin?.kind }
    /// Whether the selection sits inside title marks (《三体》).
    package var inTitleMarks: Bool { origin?.inTitleMarks ?? false }

    private var origin: ReadOrigin? {
        switch self {
        case .word(_, let origin): origin
        case .phrase(let selection): selection.origin
        case .refused: nil
        }
    }

    /// The last text `cleaned` cleaned: what it was given, and what came of it.
    private static let lastClean = Locked<(passage: [Character], range: Range<Int>, source: ReadOrigin.Source, readings: Bool, text: CleanText)?>(nil)

    /// Without the dictionary, pinyin printed over the characters is still in the text, so the
    /// eye's length test leaves Latin letters and spaces out: an annotated passage the card
    /// would take (its pinyin removed) must not be refused at the eye for the pinyin's length.
    private static func refusal(_ clean: Selection, pinyinMayRemain: Bool = false) -> Refusal? {
        guard clean.hasChinese else { return .noChinese }
        var count = clean.range.count
        if pinyinMayRemain, count > maxSelection {
            count = 0
            for c in clean.passage[clean.range] {   // stops as soon as it is too long: a whole book costs nothing
                let latin = c.isWhitespace || (c.isLetter && (c.unicodeScalars.first?.value ?? 0x3000) < 0x250)
                if !latin { count += 1; if count > maxSelection { break } }
            }
        }
        return count <= maxSelection ? nil : .tooLong
    }
}

package extension Selection {
    /// The selection cleaned as every card's is, for tools and tests.
    func trimmed() -> Selection { LookupPlan.cleaned(self) }

    /// Nothing selected: the word at `range.lowerBound`, where the pointer is.
    var isPointed: Bool { range.isEmpty && origin.source == .pointer }

    /// The origin with its context settled for a word card on this selection: `whole` when the
    /// word is all the text that was read, `none` when the reader had only the selection.
    var wordOrigin: ReadOrigin {
        var o = origin
        o.context = !isAlone ? .block : o.context == .none ? .none : .whole
        return o
    }
}

/// A value behind a lock, for the few statics more than one thread may touch.
package final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    package init(_ value: Value) { self.value = value }
    package func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}
