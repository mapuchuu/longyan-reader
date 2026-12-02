import Foundation

/// The work started for a selection before the reader asks for its card: a word's pick or a
/// phrase's translation and picks, begun when the eye appears so the card is ready, or well
/// along, at the click. One owner for both apps: it starts that work, hands it to the card
/// that opens for the same text, and stops what no card took.
///
/// The apps report what happened (the eye appeared, went, was clicked; a card closed) and
/// keep the list of picks each open card is using; what to start and what to stop is decided
/// here.
@MainActor package final class CardWork {
    package static let shared = CardWork()

    /// How each app behaved when it kept its own copy of this. The two differed in four
    /// places, marked below; until they are made one, each app keeps its own.
    package enum Habits { case mac, bridge }
    package var habits = Habits.mac

    /// The pick started for the selected word, or kept from an open card ("part of").
    private var wordPrep: (key: String, task: Task<SenseChoice, Error>)?
    private var phrasePrep: PhrasePrep?
    /// How many open cards are using each pick. A pick no card uses can be stopped.
    private var uses: [Task<SenseChoice, Error>: Int] = [:]

    private static func key(_ context: WordInContext) -> String {
        "\(context.wordRange)|\(String(context.passage))"
    }

    /// Stops a pick no open card is using.
    private func dropUnused(_ task: Task<SenseChoice, Error>?) {
        guard let task, uses[task] == nil else { return }
        task.cancel()
        if wordPrep?.task == task { wordPrep = nil }
    }

    // MARK: The eye

    /// The eye appeared for `read`: its card's work starts. Nil when the app wouldn't say
    /// what is selected: nothing starts.
    package func eyeShown(_ read: Selection?, dict: CEDict) {
        guard let read else { return }
        let selection: Selection
        switch LookupPlan.make(read, dict: dict) {
        case .refused: return
        case .phrase(let s): selection = s
        case .word(let context, _):
            let key = Self.key(context)
            let senses = dict.senses(for: context.word)
            guard wordPrep?.key != key, SenseChooser.canChoose,
                  SenseChooser.settle(context.word, at: context.wordRange, in: context.passage, senses: senses).startsPick else { return }
            // Not an open card's own work (its "part of" pick is kept in wordPrep too).
            dropUnused(wordPrep?.task)
            // (1) The Mac left a phrase's work running when a word was selected after it.
            if habits == .bridge { phrasePrep?.cancel(); phrasePrep = nil }
            wordPrep = (key, Task { try await SenseChooser.choose(for: context, senses: senses) })
            return
        }
        if phrasePrep?.matches(selection) == true { return }
        // (1) And a word's when a phrase was.
        if habits == .bridge { dropUnused(wordPrep?.task); wordPrep = nil }
        phrasePrep?.cancel()
        phrasePrep = PhrasePrep(selection, dict: dict)
    }

    /// The pointer is on the eye.
    package func eyeHovered() {}

    /// The eye went away without a click: the work started for it stops. Work an open card is
    /// using carries on.
    package func eyeGone() {
        // (2) The Mac never stopped it.
        guard habits == .bridge else { return }
        dropUnused(wordPrep?.task)
        wordPrep = nil
        phrasePrep?.cancel()
        phrasePrep = nil
    }

    // MARK: A card opens

    /// A word's card opens and wants a pick: the one started when the text was selected, if
    /// it is for this word here, else a new one. Work prepared for anything else stops. The
    /// card is now using the pick: `release` it when the card goes.
    package func claimWord(_ context: WordInContext, senses: [Sense]) -> Task<SenseChoice, Error> {
        let pick = takePrepared(context) ?? Task { try await SenseChooser.choose(for: context, senses: senses) }
        uses[pick, default: 0] += 1
        return pick
    }

    /// A word's card opens with nothing to ask the model: prepared work stops.
    package func claimNothing(_ context: WordInContext) {
        guard let prepared = takePrepared(context) else { return }
        // (3) The Mac let a pick prepared for this word run on, unused.
        if habits == .bridge { dropUnused(prepared) } else if uses[prepared] != nil { uses[prepared, default: 0] += 1 }
    }

    /// The pick prepared for this word, taken out of `wordPrep`. Whatever else was prepared stops.
    private func takePrepared(_ context: WordInContext) -> Task<SenseChoice, Error>? {
        let key = Self.key(context)
        let prepared = wordPrep.flatMap { $0.key == key ? $0.task : nil }
        let old = wordPrep?.task
        wordPrep = nil
        if prepared == nil { dropUnused(old) }
        phrasePrep?.cancel()
        phrasePrep = nil
        return prepared
    }

    /// A phrase's card opens: the work started when the text was selected, if it is for this
    /// text, else new work. Work prepared for anything else stops. The card owns what it
    /// gets, and cancels it when it goes.
    package func claimPhrase(_ selection: Selection, dict: CEDict) -> PhrasePrep {
        dropUnused(wordPrep?.task)
        wordPrep = nil
        let prep = phrasePrep.flatMap { $0.matches(selection) ? $0 : nil } ?? PhrasePrep(selection, dict: dict)
        if phrasePrep !== prep { phrasePrep?.cancel() }
        phrasePrep = nil
        return prep
    }

    /// A word card's pick for the word its character is part of: the card is using it, and it
    /// is kept as that word's prepared answer, so opening the word doesn't ask again.
    package func keepForLater(_ context: WordInContext, _ task: Task<SenseChoice, Error>) {
        uses[task, default: 0] += 1
        let old = wordPrep?.task
        wordPrep = (Self.key(context), task)
        // (4) The Mac let a pick this one replaced run on.
        if habits == .bridge { dropUnused(old) }
    }

    /// A card stopped using a pick (it closed, or another replaced it): the pick stops when no
    /// other card is using it.
    package func release(_ task: Task<SenseChoice, Error>) {
        guard let n = uses[task] else { return }
        if n > 1 { uses[task] = n - 1; return }
        uses[task] = nil
        task.cancel()
        if wordPrep?.task == task { wordPrep = nil }
    }
}
