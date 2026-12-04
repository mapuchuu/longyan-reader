import Foundation
import LongyanCore

/// --card-work FILE: a script of what a reader does with the eye, run against `CardWork` and
/// the model without the screen, to count the work it costs. One step per line:
///
///   eye<TAB>passage with the 【selection】   the eye appears for a selection the app could read
///   eye-unreadable                           … for one it couldn't
///   hover                                    the pointer reaches the eye
///   gone                                     the eye goes without a click
///   click<TAB>passage with the 【selection】 its card opens (as AppDelegate.show opens it)
///   close                                    the open card closes, and its work stops
///   close-keep                               the open card closes and its work runs on until
///                                            the next card opens (the Mac before 1.2), to
///                                            compare with `close`
///   wait<TAB>seconds
///   counts                                   print the requests so far, without waiting
///   rows                                     print the open phrase card's rows as they show
///                                            now (`…` waiting, `?` a guess), without waiting
///   settle                                   wait for the open card to have all it will get,
///                                            and for the model to finish what it has
///
/// Prints each step, each card's answer when it comes, and after every `settle` the model's
/// requests so far: asked, answered, stopped before the model read anything, stopped part
/// way, and how many times the model was loaded. Requests are counted, never timed; whether
/// one was stopped or had already answered depends on this machine's speed.
/// LONGYAN_TIMING=1 adds the model's own lines on stderr. Each card's answer and each count
/// says when it came, in seconds since the step before (`+1.2 s`); with LONGYAN_FAULT (a model
/// that hangs or fails, EmbeddedModel.injectFault) and LONGYAN_CARD_TIMEOUT that time is what
/// the reader would wait. The counts also say how many picks went on to Apple's model or the
/// translation (`fallbacks`) and how often the model's problem or timed-out flag changed.
enum CardWorkCheck {
    @MainActor static func run(_ file: String) async throws {
        let dict = try CEDict.load()
        _ = await LocalModel.isAvailable()
        print("#card-work\t\(file)\tprofile \(MachineProfile.current.kind.rawValue)")

        // The open card's work, as AppDelegate keeps it: one card at a time.
        var cardTasks: [Task<SenseChoice, Error>] = []
        var shownPrep: PhrasePrep?
        var shownPhrase: PhraseState?
        var follow: Task<Void, Never>?
        var cards = 0, eyes = 0
        var stepAt = Date()
        func since() -> String { String(format: "+%.1f s", Date().timeIntervalSince(stepAt)) }
        func cancelCardWork() {
            follow?.cancel()
            cardTasks.forEach(CardWork.shared.release)
            cardTasks = []
            shownPrep?.cancel()
            shownPrep = nil
        }
        func selection(_ marked: String) -> Selection {
            var passage: [Character] = [], lo = 0, hi = -1
            for c in marked { if c == "【" { lo = passage.count } else if c == "】" { hi = passage.count } else { passage.append(c) } }
            if hi < 0 { lo = 0; hi = passage.count }
            return Selection(passage: passage, range: lo..<hi, bounds: nil, source: .focused, appName: "CardWork")
        }
        func settle() async {
            // Until the open card has all it will get, and every request asked for has ended one
            // way or another, twice in a row.
            await follow?.value
            var quiet = 0
            while quiet < 2 {
                try? await Task.sleep(for: .milliseconds(60))
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().async { _ = EmbeddedModel.shared.memoryState(); c.resume() }
                }
                let n = EmbeddedModel.jobCounts
                quiet = n.asked == n.answered + n.skipped + n.stopped + n.failed ? quiet + 1 : 0
            }
        }
        /// What History would keep of a phrase card (AppDelegate.phraseRecord).
        func history(_ state: PhraseState) {
            let r = AppDelegate.phraseRecord(state)
            let t = r["translation"] as? String ?? ""
            print("  history: translation " + (t.isEmpty ? "none" : "\"\(t)\"") + ", rows picked \(r["resolved"] as? Int ?? 0) of \(state.tokens.count)")
        }
        func counts(_ label: String) {
            let n = EmbeddedModel.jobCounts
            print("  \(label): \(eyes) eyes, \(cards) cards; requests asked \(n.asked) (\(n.prepared) before a click), answered \(n.answered), "
                  + "stopped before reading \(n.skipped), stopped part way \(n.stopped), failed \(n.failed); model loads \(n.loads); "
                  + "fallbacks \(SenseChooser.fallbacks), flag changes \(LocalModel.flagChanges) (\(since()))")
        }

        for (i, line) in try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").enumerated() {
            let f = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard let step = f.first, !step.hasPrefix("#") else { continue }
            print("\(i + 1) \(line)")
            if step != "settle" { stepAt = Date() }
            switch step {
            case "eye" where f.count == 2:
                eyes += 1
                CardWork.shared.eyeShown(selection(f[1]), dict: dict)
            case "eye-unreadable":
                eyes += 1
                CardWork.shared.eyeShown(nil, dict: dict)
            case "hover": CardWork.shared.eyeHovered()
            case "gone": CardWork.shared.eyeGone()
            case "close":
                let state = shownPhrase
                cancelCardWork()
                shownPhrase = nil
                if let state { await follow?.value; history(state) }
            case "close-keep": break   // the next card's click stops it, as on the Mac before
            case "wait" where f.count == 2: try await Task.sleep(for: .seconds(Double(f[1]) ?? 0))
            case "counts": counts("now")
            case "rows":
                // The open phrase card's rows as they show now, without waiting: final, a guess, or
                // waiting for the model. A row no model is asked about must never be waiting.
                guard let state = shownPhrase else { print("  no phrase card open"); break }
                let passage = state.selection.passage
                var final = 0, waiting: [String] = []
                let shown = Array(state.tokens.prefix(ModelPolicy.current.rowLimit))
                let words = shown.map { t -> String in
                    let settled = SenseChooser.settle(t.text, at: t.range, in: passage, senses: state.senses[t.id] ?? [], tokens: state.tokens)
                    let model: Bool = if case .ask = settled { true } else { false }
                    if state.pending(t) { if !model { waiting.append(t.text) }; return t.text + "…" }
                    final += 1
                    return t.text + (state.isGuess(t) ? "?" : "")
                }
                print("  rows: \(final) of \(shown.count) final (\(since()); translation \(state.translation == nil ? "not yet" : "in")): " + words.joined(separator: " "))
                if !waiting.isEmpty { print("  FAIL: rows that need no model are waiting: " + waiting.joined(separator: " ")) }
            case "settle":
                await settle()
                counts("so far")
            case "click" where f.count == 2:
                cards += 1
                let n = cards
                // The card on screen before this one is replaced: History's record of it, if a phrase.
                let old = shownPhrase
                defer { if let old, shownPhrase !== old { history(old) } }
                switch LookupPlan.make(selection(f[1]), dict: dict) {
                case .refused(let why): print("  card \(n): \(why.hint)")
                case .word(let context, let origin):
                    let opening = LookupState.opening(context, dict: dict, origin: origin)
                    let senses = opening.state.senses
                    let pick: Task<SenseChoice, Error>? = opening.modelReady ? CardWork.shared.claimWord(context, senses: senses) : nil
                    if !opening.modelReady { CardWork.shared.claimNothing(context) }
                    cancelCardWork()
                    shownPhrase = nil
                    if let pick { cardTasks.append(pick) }
                    if pick == nil { print("  card \(n): \(context.word), nothing to ask: \(opening.state.choice.map { "sense \($0.senseNumber)" } ?? "no sense chosen")") }
                    follow = Task {
                        if let pick {
                            do { print("  card \(n): \(context.word) = \(try await pick.value.senseNumber) (\(since()))") }
                            catch is CancellationError { print("  card \(n): \(context.word), stopped"); return }
                            catch { opening.state.pickFailed(error); print("  card \(n): \(context.word), no answer (\(since())): \(opening.state.phase)") }
                        }
                        if let part = opening.partPick, !Task.isCancelled, !opening.state.modelGaveUp {
                            let task = Task { try await SenseChooser.choose(for: part.context, senses: part.senses) }
                            CardWork.shared.keepForLater(part.context, task)
                            cardTasks.append(task)
                            if let c = try? await task.value { print("  card \(n): part of \(part.context.word) = \(c.senseNumber) (\(since()))") }
                            else { print("  card \(n): part of \(part.context.word), no answer (\(since()))") }
                        }
                    }
                case .phrase(let s):
                    cancelCardWork()
                    let prep = CardWork.shared.claimPhrase(s, dict: dict)
                    shownPrep = prep
                    let state = PhraseState(selection: s, dict: dict)
                    shownPhrase = state
                    state.follow(prep)
                    print("  card \(n): phrase, \(prep.done ? "ready at the click" : "not ready at the click")")
                    follow = Task {
                        await prep.finished()
                        guard prep.done else { print("  card \(n): phrase, stopped"); return }
                        try? await Task.sleep(for: .milliseconds(120))
                        print("  card \(n): \(state.translation ?? "no translation") | "
                              + state.tokens.map { state.choices[$0.id].map { String($0.senseNumber) } ?? "-" }.joined(separator: " ")
                              + " (\(since()); rows given up on: \(state.failures.count))")
                        if let why = Set(state.failures.values).sorted().first { print("  card \(n): \(why)") }
                    }
                }
            default: print("  not a step")
            }
        }
        await settle()
        if let state = shownPhrase { history(state) }
        counts("end")
    }
}
