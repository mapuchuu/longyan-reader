import Foundation

/// The work started for a selection before the reader asks for its card: a word's pick or a
/// phrase's translation and picks, begun while the eye is up so the card is ready, or well
/// along, at the click. One owner for both apps: it loads the model, starts that work, hands
/// it to the card that opens for the same text, and stops what no card took.
///
/// The apps report what happened (the eye appeared, the pointer reached it, it went; a card
/// opened or closed) and keep the list of picks each open card is using. What to start, when,
/// and what to stop is decided here, from `ModelPolicy`.
@MainActor package final class CardWork {
    package static let shared = CardWork()

    /// The pick started for the selected word, or kept from an open card ("part of").
    /// `ticket`: what marks its requests as started on a guess, until a card claims it.
    private var wordPrep: (key: String, task: Task<SenseChoice, Error>, ticket: JobTicket?)?
    private var phrasePrep: PhrasePrep?
    private var phraseTicket: JobTicket?
    /// How many open cards are using each pick. A pick no card uses can be stopped.
    private var uses: [Task<SenseChoice, Error>: Int] = [:]

    /// Counts each appearance and each going of the eye. A timer set for one eye does nothing
    /// once this has moved on.
    private var eye = 0
    /// The selection the eye is up for, until its work has started.
    private var waiting: (read: Selection, dict: CEDict)?
    /// Whether the model's load has been asked for this eye.
    private var loadAsked = false

    private static func key(_ context: WordInContext) -> String {
        "\(context.wordRange)|\(String(context.passage))"
    }

    /// A pick kept in `wordPrep` that fails is no answer to hand on: it leaves, so the next card
    /// for that word (a click on the eye, "part of") asks again instead of failing at once.
    private func forgetIfItFails(_ task: Task<SenseChoice, Error>) {
        Task { @MainActor [weak self] in
            if case .failure = await task.result, self?.wordPrep?.task == task { self?.wordPrep = nil }
        }
    }

    /// Stops a pick no open card is using.
    private func dropUnused(_ task: Task<SenseChoice, Error>?) {
        guard let task, uses[task] == nil else { return }
        task.cancel()
        if wordPrep?.task == task { wordPrep = nil }
    }

    /// Memory pressure took the model: what was started for an eye and no card took stops
    /// (its requests are dropped in the hold-off anyway), so a click starts afresh and asks.
    package func modelLetGo() { dropPrepared() }

    /// Stops what was started for an eye and no card took.
    private func dropPrepared() {
        phrasePrep?.cancel()
        phrasePrep = nil
        phraseTicket = nil
        dropUnused(wordPrep?.task)
    }

    /// Runs `body` after `seconds`, unless the eye has appeared or gone again by then.
    private func after(_ seconds: TimeInterval, _ body: @escaping @MainActor (CardWork) -> Void) {
        let now = eye
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0, seconds)))
            if self.eye == now { body(self) }
        }
    }

    // MARK: The eye

    /// The eye appeared for `read`. How much that is taken to mean is the policy's: the model
    /// may load and the card's work may start now, once the eye has stayed for the dwell, or
    /// only at the pointer. Nil when the app wouldn't say what is selected: nothing is loaded
    /// and nothing starts.
    package func eyeShown(_ read: Selection?, dict: CEDict) {
        eye += 1
        waiting = nil
        // This eye moved the count on, so the last eye's timer won't stop its work: this one does,
        // as late as that one would have. A selection that can't be read starts nothing of its own.
        guard let read else { after(ModelPolicy.current.abandonAfter) { $0.dropPrepared() }; return }
        waiting = (read, dict)
        loadAsked = false
        reach(.shown)
        let policy = ModelPolicy.current
        if policy.loadAt == .dwelt || policy.prepareAt == .dwelt { after(policy.dwell) { $0.reach(.dwelt) } }
    }

    /// The pointer is on the eye.
    package func eyeHovered() { reach(.hovered) }

    /// The eye went away without a click. What was started for it and no card has taken by
    /// then stops after the policy's `abandonAfter`: the shortcut, pressed while the eye is
    /// up, hides the eye first and asks for the card a moment later. Work an open card is
    /// using carries on.
    package func eyeGone() {
        eye += 1
        waiting = nil
        after(ModelPolicy.current.abandonAfter) { $0.dropPrepared() }
    }

    /// The reader has shown this much intent for the eye's selection: load and start what the
    /// policy allows at it.
    private func reach(_ intent: ModelPolicy.Intent) {
        guard waiting != nil else { return }
        // Just after memory pressure took the model, only a card the reader asks for brings it
        // back: no load and no work on a guess. The click finds nothing prepared and asks.
        guard !EmbeddedModel.shared.heldOff else { return }
        let policy = ModelPolicy.current
        if intent >= policy.loadAt, !loadAsked {
            loadAsked = true
            LocalModel.warmUp()
        }
        if intent >= policy.prepareAt { start() }
    }

    /// Starts the card's work for the eye's selection. Work prepared for an earlier selection
    /// that no card took stops here: a word selected after a sentence doesn't wait behind it.
    private func start() {
        guard let (read, dict) = waiting else { return }
        waiting = nil
        switch LookupPlan.make(read, dict: dict) {
        case .refused:
            dropPrepared()
        case .word(let context, let origin):
            let key = Self.key(context)
            // Already prepared, or an open card's "part of" pick, kept for this.
            guard wordPrep?.key != key else { return }
            dropPrepared()
            let senses = dict.senses(for: context.word)
            guard SenseChooser.canChoose, origin.kind.picksMeanings,
                  SenseChooser.settle(context.word, at: context.wordRange, in: context.passage, senses: senses,
                                      alone: origin.context != .block).startsPick else { return }
            // The model is told this is work on a guess (`JobLevel.prepared`), until a card takes it.
            let ticket = JobTicket()
            wordPrep = (key, Task {
                try await ModelJob.$level.withValue(.prepared) {
                    try await ModelJob.$ticket.withValue(ticket) { try await SenseChooser.choose(for: context, senses: senses) }
                }
            }, ticket)
            forgetIfItFails(wordPrep!.task)
        case .phrase(let selection):
            if phrasePrep?.matches(selection) == true { return }
            dropPrepared()
            let ticket = JobTicket()
            phraseTicket = ticket
            // (The phrase's own task starts inside, and takes these with it.)
            phrasePrep = ModelJob.$level.withValue(.prepared) {
                ModelJob.$ticket.withValue(ticket) { PhrasePrep(selection, dict: dict) }
            }
        }
    }

    // MARK: A card opens

    /// A word's card opens and wants a pick: the one started when the text was selected, if
    /// it is for this word here, else a new one. Work prepared for anything else stops. The
    /// card is now using the pick: `release` it when the card goes.
    package func claimWord(_ context: WordInContext, senses: [Sense]) -> Task<SenseChoice, Error> {
        let pick = takePrepared(context, claim: true) ?? Task { try await SenseChooser.choose(for: context, senses: senses) }
        uses[pick, default: 0] += 1
        return pick
    }

    /// A word's card opens with nothing to ask the model: prepared work stops.
    package func claimNothing(_ context: WordInContext) {
        dropUnused(takePrepared(context, claim: false))
    }

    /// The pick prepared for this word, taken out of `wordPrep`. Whatever else was prepared stops.
    private func takePrepared(_ context: WordInContext, claim: Bool) -> Task<SenseChoice, Error>? {
        waiting = nil
        let key = Self.key(context)
        let prepared = wordPrep.flatMap { $0.key == key ? $0.task : nil }
        if claim, prepared != nil { wordPrep?.ticket?.claim() }
        let old = wordPrep?.task
        wordPrep = nil
        if prepared == nil { dropUnused(old) }
        phrasePrep?.cancel()
        phrasePrep = nil
        phraseTicket = nil
        return prepared
    }

    /// A phrase's card opens: the work started when the text was selected, if it is for this
    /// text, else new work. Work prepared for anything else stops. The card owns what it
    /// gets, and cancels it when it goes.
    package func claimPhrase(_ selection: Selection, dict: CEDict) -> PhrasePrep {
        waiting = nil
        dropUnused(wordPrep?.task)
        wordPrep = nil
        let prep = phrasePrep.flatMap { $0.matches(selection) ? $0 : nil } ?? PhrasePrep(selection, dict: dict)
        if phrasePrep === prep { phraseTicket?.claim() } else { phrasePrep?.cancel() }
        phrasePrep = nil
        phraseTicket = nil
        return prep
    }

    /// A word card's pick for the word its character is part of: the card is using it, and it
    /// is kept as that word's prepared answer, so opening the word doesn't ask again.
    package func keepForLater(_ context: WordInContext, _ task: Task<SenseChoice, Error>) {
        uses[task, default: 0] += 1
        let old = wordPrep?.task
        wordPrep = (Self.key(context), task, nil)
        forgetIfItFails(task)
        dropUnused(old)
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
