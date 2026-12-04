import Foundation

package enum NuanceTag: String, CaseIterable {
    case none
    case lostInTranslation
    case culturalContext
}

package struct SenseChoice {
    package var senseNumber: Int
    package var meaningHere: String
    package var tag: NuanceTag = .none
    package var note: String = ""
    /// True when the model refused and the sense was matched to a translation instead.
    package var viaTranslation = false

    package init(senseNumber: Int, meaningHere: String, tag: NuanceTag = .none, note: String = "", viaTranslation: Bool = false) {
        self.senseNumber = senseNumber; self.meaningHere = meaningHere; self.tag = tag; self.note = note
        self.viaTranslation = viaTranslation
    }
}

/// Chooses which dictionary sense fits the passage: the reading model, else the system's own
/// model when there is one (`Platform.sensePicker`, Apple's on-device model on the Mac).
/// The model never writes definitions; it picks from the numbered list.
/// A pick `SenseChooser.refusesPick` turned down: no pick, and nothing to say about it.
package struct VulgarPick: Error {}

package enum SenseChooser {
    /// Whether the system's model can pick (Apple's needs macOS 26; below that only the local model picks).
    static var isAvailable: Bool { Platform.sensePicker?.isAvailable ?? false }

    /// Whether any sense picker can run: the local model (as last checked) or Apple's. Cards
    /// and phrase picks gate on this; gating on Apple's model alone left Macs without Apple
    /// Intelligence on dictionary order even with the local model running.
    package static var canChoose: Bool { LocalModel.lastKnownAvailable || isAvailable }

    /// Why no sense picker can run, for the card's dictionary-order line.
    package static var noPickerReason: String {
        if let why = LocalModel.problem?.reason { return why }
        return LocalModel.enabled ? "download the reading model to pick the meaning here" : "Apple's model: \(unavailableReason)"
    }

    package static var unavailableReason: String { Platform.sensePicker?.unavailableReason ?? "not on this system" }

    // Kept short: longer instructions made the on-device model refuse ordinary sentences.
    // The model only picks a sense; notes from a 3B model were confidently wrong, so it
    // writes none (good notes need to be written ahead of time by a stronger model).
    package static let instructions = """
    You help an English speaker read Chinese. You get a Chinese passage with one word marked 【like this】 and that word's numbered dictionary senses. \
    Say what the marked word alone means here, then pick the matching sense. Never invent a sense.
    """

    /// No pinyin in the prompt: repeated syllables like "kuan1 rong2" (or tone-marked ü)
    /// make the on-device model reject the whole prompt as an unsupported language.
    /// The English glosses are enough to tell the senses apart; the card shows pinyin itself.
    package static func prompt(_ passage: String, word: String, senses: [Sense]) -> String {
        let list = senses.enumerated().map { i, s in "\(i + 1). \(s.gloss)" }
        return """
        Passage: \(passage)
        Marked word: \(word)
        Senses:
        \(list.joined(separator: "\n"))
        """
    }

    /// The on-device model sometimes rejects ordinary text (a false "unsupported language"
    /// or a guardrail violation). Retry with just the sentence; if it still refuses,
    /// translate the sentence on-device and take the sense that matches the translation.
    package static func choose(for context: WordInContext, senses: [Sense]) async throws -> SenseChoice {
        switch settle(context.word, at: context.wordRange, in: context.passage, senses: senses) {
        case .only(let choice), .rule(let choice): return choice
        case .noSenses, .grammar, .alone, .ask: break   // callers keep these away; as before, the model is asked
        }
        let senses = senses.forModel
        let choice = cleaned(try await chooseRaw(for: context, senses: senses), senses: senses)
        // 了 in 了不起 is liǎo whatever the model says: a meaning with another reading would
        // contradict the card's "Part of" line. Take that reading's first meaning instead.
        if let reading = GrammarWords.readingInWord(context.word, in: context.passage, at: context.wordRange.lowerBound),
           let picked = senses[safe: choice.senseNumber - 1], !Reading.same(picked.pinyin, reading),
           let i = senses.firstIndex(where: { Reading.same($0.pinyin, reading) }) {
            return SenseChoice(senseNumber: i + 1, meaningHere: headlineGloss(senses[i]))
        }
        if refusesPick(context.word, senses[safe: choice.senseNumber - 1]) { throw VulgarPick() }
        // 就得当即验货: a short sentence can make the model read 得 as de, which the words around it rule out.
        if context.word == "得", let dict = CEDict.current {
            let tokens = Segmenter.phrase(0..<context.passage.count, in: context.passage, dict: dict)
            if let token = tokens.first(where: { $0.range == context.wordRange }) {
                return PhraseState.correctedDe(choice, senses: senses, at: token, in: tokens)
            }
        }
        return choice
    }

    /// A model's pick of a character's vulgar sense (日 in 琴日 as "to fuck"): never taken. The card
    /// shows its meanings with nothing chosen and no line; a phrase row shows its usual guess.
    /// A word whose marked sense is its meaning (坑爹) keeps it.
    package static func refusesPick(_ word: String, _ sense: Sense?) -> Bool {
        word.count == 1 && sense.map { CEDict.isVulgar($0.gloss) } == true
    }

    /// The model's "meaning here" line is meant to be a few English words for the word
    /// itself. Models sometimes answer in Chinese (退休金 → "退休金") or describe the
    /// whole sentence; both read wrong on the card, so fall back to the chosen sense's gloss.
    static func cleaned(_ choice: SenseChoice, senses: [Sense]) -> SenseChoice {
        var c = choice
        let meaning = c.meaningHere.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let wordCount = meaning.split(whereSeparator: { $0 == " " || $0 == "/" }).count
        // Over six words, or long enough to have hit the output cap (and been cut off), is
        // a definition or a sentence rather than a gloss.
        if meaning.isEmpty || meaning.contains(where: isCJK) || wordCount > 6 || meaning.count >= 45,
           let sense = senses[safe: c.senseNumber - 1] {
            c.meaningHere = headlineGloss(sense)
        } else {
            c.meaningHere = meaning
        }
        return c
    }

    /// How many picks went on to Apple's model or the translation, for --card-work.
    private static let fallbackLock = NSLock()
    nonisolated(unsafe) private static var _fallbacks = 0
    package static var fallbacks: Int { fallbackLock.withLock { _fallbacks } }

    private static func chooseRaw(for context: WordInContext, senses: [Sense]) async throws -> SenseChoice {
        // A stronger local model (Ollama), when running, picks on its own: on the held-out
        // note test Qwen3.5 9B alone got 51/52 with no wrong notes, and the tie-break rules
        // (built around the 3B model's habits) pulled it down to 39/52. LONGYAN_TIEBREAK=1
        // re-applies them for comparison.
        if await LocalModel.isAvailable() {
            do {
                let choice = try await LocalModel.choose(context, senses: senses)
                if ProcessInfo.processInfo.environment["LONGYAN_TIEBREAK"] == "1", let picker = Platform.sensePicker {
                    return await picker.reconsider(choice, context: context, senses: senses)
                }
                return choice
            } catch let e as NoSenseFits {
                throw e   // the model read the sentence and nothing fit: don't guess another way
            } catch let e as LocalModel.TimedOut {
                throw e   // the card has waited as long as it waits: it stops here and says so
            } catch {
                // A cancel is a cancel: no other model is asked for a card that is gone.
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
            }             // not answering: fall back below
        }
        try Task.checkCancellation()
        fallbackLock.withLock { _fallbacks += 1 }
        var lastError: Error?
        // LONGYAN_SKIP_MODEL=1 exercises the translation fallback in tests.
        let passages = ProcessInfo.processInfo.environment["LONGYAN_SKIP_MODEL"] == "1"
            ? [] : [context.markedPassage, context.markedSentence]
        // Apple's model may be off (the local model was expected but stopped answering): go
        // straight to matching the translation.
        for passage in passages where isAvailable {
            guard let picker = Platform.sensePicker else { break }
            do {
                let choice = try await picker.choose(passage: passage, word: context.word, senses: senses)
                return await picker.reconsider(choice, context: context, senses: senses)
            } catch {
                lastError = error
            }
        }
        if let translation = try? await Translator.translate(context.sentence),
           let i = senseMatching(translation: translation, senses: senses, word: context.word) {
            return SenseChoice(senseNumber: i + 1, meaningHere: shortGloss([senses[i]]), viaTranslation: true)
        }
        throw lastError ?? NSError(domain: "LongyanReader", code: 2,
                                   userInfo: [NSLocalizedDescriptionKey: "no sense matched the translation"])
    }

    /// The model's short meaningHere is usually better than its sense number
    /// (校长: "school principal" but sense "president"). If the chosen sense shares
    /// no word with meaningHere and exactly one other sense does, take that one.
    package static func agreeingSense(_ choice: SenseChoice, senses: [Sense]) -> Int {
        let want = glossWords(choice.meaningHere)
        guard !want.isEmpty else { return choice.senseNumber }
        let overlaps = senses.map { !glossWords($0.gloss).isDisjoint(with: want) }
        if overlaps[choice.senseNumber - 1] { return choice.senseNumber }
        let matching = overlaps.indices.filter { overlaps[$0] }
        return matching.count == 1 ? matching[0] + 1 : choice.senseNumber
    }

    /// Content words of an English gloss, crudely stemmed (principal/principals, finish/finished).
    static func glossWords(_ s: String) -> Set<String> {
        let stop: Set<String> = ["the", "a", "an", "to", "of", "in", "on", "for", "and", "or", "be", "is", "etc", "sb", "sth",
                                 "with", "used", "form", "bound", "one", "his", "her", "its", "their", "this", "that"]
        var out: Set<String> = []
        for part in s.lowercased().split(whereSeparator: { !$0.isLetter }) {
            var word = String(part)
            guard word.count > 2, !stop.contains(word) else { continue }
            if word.count > 3, word.hasSuffix("s") { word.removeLast() }
            out.insert(String(word.prefix(5)))
        }
        return out
    }

    /// The sense whose gloss shares the most words with an English translation of the
    /// passage, or nil when none does. Instant; used for a phrase's first-pass glosses.
    /// On a tie, a sense with a prewritten note wins, so its note gets shown.
    package static func senseMatching(translation: String, senses: [Sense], word: String? = nil) -> Int? {
        let scores = overlapScores(translation: translation, senses: senses)
        guard let best = scores.max(), best > 0 else { return nil }
        let tied = scores.indices.filter { scores[$0] == best }
        if let word, let noted = tied.first(where: { NotesStore.note(word, senses[$0]) != nil }) { return noted }
        return tied.first
    }

    package static func overlapScores(translation: String, senses: [Sense]) -> [Int] {
        let words = glossWords(translation)
        return senses.map { sense in
            glossWords(sense.gloss).filter { g in words.contains { w in w == g || (min(w.count, g.count) >= 4 && (w.hasPrefix(g) || g.hasPrefix(w))) } }.count
        }
    }

    /// What is known about a word's meaning before any model runs.
    package enum Settled {
        /// Not in the dictionary.
        case noSenses
        /// 的 and 了: a fixed line, sense number 0 (`GrammarWords`).
        case grammar(GrammarWord)
        /// One meaning: nothing to choose.
        case only(SenseChoice)
        /// A note cue or a position rule decides.
        case rule(SenseChoice)
        /// Several meanings and no sentence: dictionary order.
        case alone
        /// The model picks.
        case ask

        /// Whether a card starts a pick (`choose`) for this word. A cue's answer still comes
        /// back through `choose`, at once and with no model call, as it did before `settle`;
        /// so a card for it opens the same way as one the model answers.
        package var startsPick: Bool {
            switch self {
            case .rule, .ask: true
            case .noSenses, .grammar, .only, .alone: false
            }
        }
    }

    /// The one place that says whether a word needs the model. Cards, phrase rows and the
    /// work started ahead of a click all ask here, so a new rule is a new line in this
    /// function and not a check in each of them. Costs no model call and reads only the
    /// dictionary's `senses` and the passage.
    ///
    /// `alone` is a word with no sentence around it. `tokens` is the phrase's words when the
    /// word is a phrase row: the position rules read the word before, so they apply only then.
    package static func settle(_ word: String, at range: Range<Int>, in passage: [Character], senses: [Sense],
                               alone: Bool = false, tokens: [PhraseToken]? = nil) -> Settled {
        guard let first = senses.first else { return .noSenses }
        if let grammar = GrammarWords.entry(word, in: passage, at: range.lowerBound) { return .grammar(grammar) }
        if senses.count == 1 { return .only(SenseChoice(senseNumber: 1, meaningHere: headlineGloss(first))) }
        // With no sentence a pick would be a guess shown as an answer; a cue has nothing to read either.
        if alone { return .alone }
        // 的 / 了 inside a word that reads them otherwise (目的 dì, 打的 dī): that reading's meaning
        // when it has only one; 了解's liǎo has four, and the model picks among them.
        if let reading = GrammarWords.readingInWord(word, in: passage, at: range.lowerBound) {
            let matching = senses.indices.filter { Reading.same(senses[$0].pinyin, reading) }
            if matching.count == 1, let i = matching.first {
                return .rule(SenseChoice(senseNumber: i + 1, meaningHere: headlineGloss(senses[i])))
            }
        }
        if let n = NoteCues.senseNumber(word, at: range, in: passage, senses: senses) {
            return .rule(SenseChoice(senseNumber: n, meaningHere: headlineGloss(senses[n - 1])))
        }
        // Grammar words whose position gives them away; the 4B model reads them wrong often
        // enough (安抚和平衡's 和 "harmonious", 一两个人's 一 "single"). LONGYAN_NO_RULES=1 leaves
        // them to the model, for comparison.
        if let tokens, ProcessInfo.processInfo.environment["LONGYAN_NO_RULES"] != "1",
           let token = tokens.first(where: { $0.range == range }),
           let i = PhraseState.grammarSense(token, tokens: tokens, passage: passage, senses: senses) {
            return .rule(SenseChoice(senseNumber: i + 1, meaningHere: headlineGloss(senses[i])))
        }
        // Later rules go here, each returning `.rule` (1.2: 地 / 得 and lists of synonyms; 1.3: the pattern table).
        return .ask
    }

    package static func trace(_ s: String) {
        if ProcessInfo.processInfo.environment["LONGYAN_TRACE"] == "1" { print("    · " + s) }
    }
}
