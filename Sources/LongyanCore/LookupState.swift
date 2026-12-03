import Foundation
import Observation

/// Everything the popup shows for one lookup. Filled in two steps:
/// dictionary data immediately, then the model's choice when it arrives.
@MainActor
@Observable
package final class LookupState {
    package enum Phase: Equatable { case choosing, chosen, dictionaryOnly(String), failed(String) }

    package let context: WordInContext
    package let senses: [Sense]
    package var phase: Phase
    package var choice: SenseChoice?
    package var showAllSenses = false
    @ObservationIgnored package var onLayoutChange: () -> Void = {}

    /// The word a lone character belongs to here (彻 in 彻底), with its meaning in the sentence;
    /// for a word of several meanings that arrives after the character's own.
    package struct PartOf {
        package let word: String
        package var pinyin: String
        package var meaning: String?
        package init(word: String, pinyin: String, meaning: String?) { self.word = word; self.pinyin = pinyin; self.meaning = meaning }
    }
    package var partOf: PartOf?
    /// Said under the meaning when the text is not Mandarin (`TextKind.cardLine`): the card
    /// reads every text as Mandarin, and this is where it says so.
    package var kindLine: String?
    /// What the text was found to be, for a card opened from this one ("part of").
    package var textKind: TextKind = .mandarin
    /// For a word of several characters: one of them has more than one reading (长 in 长得),
    /// so Listen gives the voice the word's pinyin (`SpeechPlan.pinyin`). Set by `opening`.
    package var hasManyReadingCharacter = false
    /// Opens the card for `partOf`'s word.
    @ObservationIgnored package var openPartOf: () -> Void = {}

    /// Set for 的 and 了, which show a fixed line instead of a chosen sense (`senseNumber` 0).
    package private(set) var grammar: GrammarWord?

    /// Set once the reader picks a meaning; a model answer arriving later doesn't replace it.
    package private(set) var userPicked = false
    /// The card's pick timed out (`pickFailed`): nothing more is asked of the model for it.
    package internal(set) var modelGaveUp = false
    /// The model's own answer, kept so the reader can go back to it.
    package var suggested: SenseChoice?
    /// Called when the reader changes the meaning (for History).
    @ObservationIgnored package var onUserPick: (SenseChoice) -> Void = { _ in }

    /// The reader picks a meaning. Clicking the one already chosen changes nothing, so the
    /// model's headline (理解: "to understand") isn't swapped for the dictionary's wording.
    package func pick(_ index: Int) {
        guard senses.indices.contains(index), choice?.senseNumber != index + 1 else { return }
        if let suggested, suggested.senseNumber == index + 1 {
            useSuggested()
            return
        }
        userPicked = true
        choice = SenseChoice(senseNumber: index + 1, meaningHere: headlineGloss(senses[index]))
        phase = .chosen
        onLayoutChange()
        onUserPick(choice!)
    }

    /// Back to the model's answer, with its own wording.
    package func useSuggested() {
        guard let suggested else { return }
        userPicked = false
        choice = suggested
        phase = .chosen
        onLayoutChange()
        onUserPick(suggested)
    }

    /// True when the headline is the model's reading of this passage rather than dictionary wording.
    package var isContextual: Bool {
        guard !userPicked, let choice, let sense = senses[safe: choice.senseNumber - 1] else { return false }
        let text = choice.meaningHere.lowercased()
        return !Gloss.readable(sense.gloss).lowercased().contains(text)
            && !text.contains(headlineGloss(sense).lowercased())
    }

    /// The model's answer arrived: show it unless the reader has already chosen.
    package func receive(_ answer: SenseChoice) {
        suggested = answer
        guard !userPicked else { return }
        choice = answer
        phase = .chosen
    }

    package init(context: WordInContext, senses: [Sense], phase: Phase) {
        self.context = context
        self.senses = senses
        self.phase = phase
        grammar = GrammarWords.entry(context.word, in: context.passage, at: context.wordRange.lowerBound)
        if let grammar, !senses.isEmpty {
            suggested = SenseChoice(senseNumber: 0, meaningHere: grammar.summary)
            choice = suggested
            self.phase = .chosen
        }
    }

    package var chosenIndex: Int? { choice.map { $0.senseNumber - 1 } }
    package var headerPinyin: String {
        if !userPicked, let grammar { return grammar.reading }
        // Nothing picked yet: 了 in 了解 reads liǎo, as its "Part of" line says, not senses[0]'s le.
        if chosenIndex == nil, let reading = GrammarWords.readingInWord(context.word, in: context.passage, at: context.wordRange.lowerBound) {
            return reading
        }
        return senses[safe: chosenIndex ?? 0]?.pinyin ?? ""
    }
}

package extension LookupState {
    /// What Copy puts on the clipboard: the word that was looked up, as it appears in the text.
    var copyText: String { context.word }

    /// The note the card shows: the chosen sense's note, else a usage note (none while nothing is chosen
    /// unless it can't turn out wrong).
    var shownNote: StoredNote? {
        // A surname: a note on the character's ordinary use would teach the wrong thing.
        if grammar?.isName == true, !userPicked { return nil }
        let note = CardNote.note(context.word, sense: chosenIndex.flatMap { senses[safe: $0] }, senses: senses,
                                 in: context.passage, at: context.wordRange.lowerBound)
        // Japanese or Cantonese text: the Mandarin usage of the same characters would mislead.
        if note?.tag == StoredNote.usageTag, !textKind.picksMeanings { return nil }
        return note
    }

    /// What Add to Anki adds: the card as it stands, with the meaning the reader sees.
    var ankiNote: AnkiNote? {
        let sense = senses[safe: chosenIndex ?? 0]
        guard let meaning = choice?.meaningHere ?? sense.map(headlineGloss) else { return nil }
        let dictionary = sense.map { Gloss.readable($0.gloss) } ?? ""
        return AnkiNote(chinese: context.word, pinyin: Pinyin.marked(headerPinyin), meaning: meaning,
                        sentence: context.sentence == context.word ? "" : context.markedSentence,
                        dictionary: dictionary.lowercased() == meaning.lowercased() ? "" : dictionary,
                        note: shownNote?.shown ?? "")
    }
}

/// What a card's Listen button says, and its tooltip.
package struct SpeechPlan: Equatable {
    package let text: String
    package let help: String
    /// For a character with more than one reading: this card's reading as numbered pinyin
    /// ("dei3"), which Apple's Mandarin voices read as that syllable and nothing else. The
    /// speaker says it instead of `text` when its voice passes `Speaker`'s check.
    package let pinyin: String?
    /// The tooltip when `pinyin` is what is said.
    package let pinyinHelp: String?
    /// For a phrase: `text` in pieces, each word a voice can misread with its row's reading as
    /// numbered pinyin ("zhang3 de5"). The speaker says the pinyin only for the pieces its voice
    /// reads another way. Empty when no word has one.
    package let pieces: [SpeechPiece]
    package init(text: String, help: String, pinyin: String? = nil, pinyinHelp: String? = nil, pieces: [SpeechPiece] = []) {
        self.text = text; self.help = help; self.pinyin = pinyin; self.pinyinHelp = pinyinHelp; self.pieces = pieces
    }
}

package struct SpeechPiece: Equatable {
    package let text: String
    package let pinyin: String?
}

package enum Reading {
    /// Whether two numbered readings sound the same: same syllables, same tones, a neutral
    /// tone matching any (关系 guan1 xi5 and guan1 xi4 are one word) unless `neutralMatchesAny`
    /// is false (得 de and dé are two words).
    package static func same(_ a: String, _ b: String, neutralMatchesAny: Bool = true) -> Bool {
        let x = a.lowercased().split(separator: " "), y = b.lowercased().split(separator: " ")
        guard x.count == y.count else { return false }
        return zip(x, y).allSatisfy { s, t in
            let (sb, st) = split(s), (tb, tt) = split(t)
            return sb == tb && (st == tt || neutralMatchesAny && (st == 5 || tt == 5))
        }
    }

    /// One numbered syllable as a voice is given it: lower case, ü as v, the neutral tone as 5
    /// ("Shan4" → "shan4", "nu:3" → "nv3", "de" → "de5"). The erhua r5 (花儿) is er5, which
    /// Tingting says in 2% of 儿's length. Nil for a syllable with no vowel (m2, hng5, xx5: a
    /// voice spells those out), more than one syllable, or anything else.
    package static func spoken(_ reading: String) -> String? {
        var s = reading.lowercased().replacingOccurrences(of: "u:", with: "v").replacingOccurrences(of: "ü", with: "v")
        if let last = s.last, !last.isNumber { s += "5" }
        if s == "r5" { s = "er5" }
        guard let tone = s.last?.wholeNumberValue, (1...5).contains(tone), s.count >= 2 else { return nil }
        let letters = s.dropLast()
        guard letters.allSatisfy({ ("a"..."z").contains($0) }), letters.contains(where: { "aeiouv".contains($0) }) else { return nil }
        return s
    }

    /// A word's numbered reading as a voice is given it, one syllable per character, each as
    /// `spoken` makes it, separated by spaces ("zhang3 de5"). Nil when any syllable has no
    /// form, the count differs (letters, 一点儿 yī diǎnr), the word has erhua (花儿 huā r: er5
    /// would be a syllable of its own), or holds 一 or 不, whose tone change the voice makes
    /// for the characters but not for the pinyin (一个 yí gè, "yi1 ge4" stays yī).
    package static func spoken(_ reading: String, word: String) -> String? {
        let syllables = reading.split(separator: " ").map(String.init)
        guard syllables.count == word.count, !word.contains(where: { "一不儿兒".contains($0) }),
              !syllables.contains(where: { $0.lowercased().hasPrefix("r") && $0.count <= 2 }) else { return nil }
        let parts = syllables.compactMap(spoken)
        return parts.count == syllables.count ? parts.joined(separator: " ") : nil
    }

    /// Whether a character's everyday senses have more than one reading, the neutral tone counting as one.
    package static func many(_ senses: [Sense]) -> Bool {
        var readings: [String] = []
        for s in senses where !s.rare && !readings.contains(where: { same($0, s.pinyin, neutralMatchesAny: false) }) { readings.append(s.pinyin) }
        return readings.count > 1
    }

    private static func split(_ syllable: Substring) -> (String, Int) {
        guard let last = syllable.last, let tone = last.wholeNumberValue else { return (String(syllable), 5) }
        return (String(syllable.dropLast()), tone)
    }
}

package extension LookupState {
    /// The word alone when the voice will say it the way this card reads it: a word with one
    /// reading, or a longer word read its everyday way (the first, in the hand-set order).
    /// A character with more than one reading is never read alone: what a voice says for a
    /// bare character is its own choice, often not the everyday one (Tingting: 得 de, 地 dì,
    /// 觉 jué, 重 zhòng). It is read in context instead: the word it's part of here (好学),
    /// else the clause around it.
    var speech: SpeechPlan {
        let word = context.word
        let lone = word.count == 1
        // A character's readings differ by any tone, the neutral one too: 得 dé, de and děi.
        let same = { (a: String, b: String) in Reading.same(a, b, neutralMatchesAny: !lone) }
        let common = senses.filter { !$0.rare }
        var readings: [String] = []
        for s in common where !readings.contains(where: { same($0, s.pinyin) }) { readings.append(s.pinyin) }
        let here = headerPinyin
        // A reading unlike any everyday sense (a surname, 单 Shàn; a rare sense) counts as another.
        if !here.isEmpty, !readings.contains(where: { same($0, here) }) { readings.append(here) }
        // Said as pinyin where the voice allows (`SpeechPlan.pinyin`), else as below. Only a known
        // reading: before a pick `here` is just the first sense's. A longer word only when one of
        // its characters has more than one reading: the voice reads it its own way (长得 cháng de).
        let known = readings.count <= 1 || choice != nil || userPicked || grammar != nil
        let pinyin = lone ? (readings.count <= 1 ? nil : known ? Reading.spoken(here) : partSyllable.flatMap(Reading.spoken))
                          : (known && hasManyReadingCharacter ? Reading.spoken(here, word: word) : nil)
        let pinyinHelp = pinyin.map { _ in "Listen to “\(word)” read \(Pinyin.marked(here))" }
        if readings.count <= 1 || here.isEmpty || !lone && same(here, common.first?.pinyin ?? here) {
            return SpeechPlan(text: word, help: "Listen to “\(word)”", pinyin: pinyin, pinyinHelp: pinyinHelp)
        }
        if let part = partOf {
            return SpeechPlan(text: part.word, help: "Listen to “\(part.word)” (\(word) alone has another reading)", pinyin: pinyin, pinyinHelp: pinyinHelp)
        }
        let around = clause
        return SpeechPlan(text: around, help: around == word ? "Listen to “\(word)”" : "Listen in context (\(word) alone has another reading)",
                          pinyin: pinyin, pinyinHelp: pinyinHelp)
    }

    /// This character's own syllable in the word it's part of (银行 hang2 → 行 hang2), when
    /// that word's meaning is settled (until then its pinyin is its first sense's: 花儿 the
    /// folk song, huā ér), it has one syllable per character, and it sits in the passage at
    /// only one place around the character. Nil otherwise.
    private var partSyllable: String? {
        guard let part = partOf, part.meaning != nil else { return nil }
        let chars = Array(part.word), syllables = part.pinyin.split(separator: " ")
        guard chars.count == syllables.count else { return nil }
        let p = context.passage, at = context.wordRange.lowerBound
        let found = (max(0, at - chars.count + 1)...at).filter { start in
            start + chars.count <= p.count && Array(p[start..<(start + chars.count)]) == chars
        }
        let picks = Set(found.map { String(syllables[at - $0]) })
        return picks.count == 1 ? picks.first : nil
    }

    /// The clause around the word, up to its punctuation, within about 20 characters each way.
    private var clause: String {
        let stops: Set<Character> = ["。", "！", "？", "；", "，", "、", "：", "!", "?", ";", ",", ":", "\n", "“", "”", "「", "」"]
        let p = context.passage, r = context.wordRange
        var lo = r.lowerBound, hi = r.upperBound
        while lo > 0, !stops.contains(p[lo - 1]), r.lowerBound - lo < 20 { lo -= 1 }
        while hi < p.count, !stops.contains(p[hi]), hi - r.upperBound < 20 { hi += 1 }
        return String(p[lo..<hi]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

package extension TextKind {
    /// What a word card says when the text is not Mandarin, under a meaning that was picked.
    /// Nothing for `mixed`: unsure says nothing.
    var cardLine: String? {
        switch self {
        case .japanese: "This looks like Japanese · read here as Chinese"
        case .cantonese: "This looks like Cantonese · the pinyin is Mandarin"
        case .mandarin, .mixed, .noChinese: nil
        }
    }

    /// What a phrase card says under the translation.
    var phraseLine: String? {
        switch self {
        case .japanese: "This looks like Japanese · the words below are read as Chinese"
        case .cantonese: "This looks like Cantonese · the pinyin below is Mandarin"
        case .mandarin, .mixed, .noChinese: nil
        }
    }
}

package extension LookupState {
    struct Opening {
        package let state: LookupState
        /// Whether a pick should be started for this word (`SenseChooser.Settled.startsPick`, and a picker to run it).
        package let modelReady: Bool
        /// The word a lone character belongs to, to open from its card.
        package let whole: WordInContext?
        /// That word, when its meaning still needs the model.
        package let partPick: (context: WordInContext, senses: [Sense])?
    }

    /// What a word card opens with. Without a model to pick, the everyday meaning goes first
    /// and the card says why it's in dictionary order. A word that came with no sentence
    /// (`origin.context` is not `block`) stays in dictionary order too: a pick would be a
    /// guess shown as an answer. A lone character inside a longer word (彻 in 彻底) also
    /// shows that word: a word with one meaning, or one a cue settles, at once; otherwise
    /// `partPick` is the pick to make after the character's own (八卦 is gossip, not trigrams).
    /// What needs the model is `SenseChooser.settle`'s to say. A word with one meaning opens
    /// chosen, with no pick to wait for, whether or not there is a model.
    /// Text that is not Mandarin (`origin.kind`) says so. For Japanese nothing is picked at all,
    /// by the model or for a word of one meaning: the meanings listed are the Chinese word's.
    static func opening(_ context: WordInContext, dict: CEDict, origin: ReadOrigin = ReadOrigin(source: .focused)) -> Opening {
        let alone = origin.context != .block
        var senses = dict.senses(for: context.word)
        let settled = SenseChooser.settle(context.word, at: context.wordRange, in: context.passage, senses: senses, alone: alone)
        let kind = origin.kind
        let modelReady = SenseChooser.canChoose && settled.startsPick && kind.picksMeanings
        // Why the card has no pick, when it has none: worded in one place (`AppStatus.noPickLine`).
        var why = AppStatus.NoPick.noModel, known: SenseChoice?, fixedLine = false, inDictionary = true
        switch settled {
        case .noSenses: inDictionary = false
        case .grammar(let g): fixedLine = !g.isName || kind.picksMeanings   // `init` sets its line
        case .only(let choice): known = choice
        case .alone: why = .alone(origin)
        // A cue or a rule needs no model: with none to pick, its answer is the card's.
        case .rule(let choice): if !SenseChooser.canChoose { known = choice }
        case .ask: break
        }
        // The text not being Mandarin matters more than why there is no pick.
        if kind.cardLine != nil { why = .notMandarin(kind) }
        // No model will pick, so nothing reads this list but the card: the everyday meaning goes first.
        if !modelReady, !fixedLine, known == nil, case let i = dict.everydayIndex(for: context.word, in: senses), i > 0 {
            senses.insert(senses.remove(at: i), at: 0)
        }
        let noPick = Phase.dictionaryOnly(inDictionary ? StatusCenter.shared.fresh.noPickLine(why) : Gloss.notInDictionary)
        let state = LookupState(context: context, senses: senses, phase: modelReady ? .choosing : noPick)
        // One meaning: the card opens complete, with or without a model. There is no order to explain.
        if let known {
            state.suggested = known
            state.choice = known
            state.phase = .chosen
        }
        state.textKind = kind
        state.kindLine = kind.cardLine
        state.hasManyReadingCharacter = context.word.count > 1 && context.word.contains { Reading.many(dict.senses(for: String($0))) }
        if !kind.picksMeanings {
            if state.grammar?.isName == true { state.grammar = nil }   // a Chinese surname reading would be a guess
            state.suggested = nil
            state.choice = nil
            state.phase = noPick
        }
        var whole: WordInContext?
        var partPick: (context: WordInContext, senses: [Sense])?
        if kind.picksMeanings, let r = Segmenter.enclosingWord(of: context.wordRange, in: context.passage, dict: dict) {
            let w = Segmenter.context(for: r, in: context.passage)
            let wordSenses = dict.senses(for: w.word)
            var settled: Int?
            switch SenseChooser.settle(w.word, at: r, in: context.passage, senses: wordSenses) {
            case .only(let choice), .rule(let choice): settled = choice.senseNumber
            case .noSenses, .grammar, .alone, .ask: break
            }
            if let first = wordSenses.first {
                let sense = settled.flatMap { wordSenses[safe: $0 - 1] }
                state.partOf = .init(word: w.word, pinyin: (sense ?? first).pinyin, meaning: sense.map { Gloss.short($0.gloss) })
                whole = w
                if sense == nil, SenseChooser.canChoose { partPick = (w, wordSenses) }
            }
        }
        return Opening(state: state, modelReady: modelReady, whole: whole, partPick: partPick)
    }

    /// The model couldn't pick: the card stays in dictionary order and says why, in the
    /// status's words. The error's own text goes no further than here.
    /// A timed-out pick also ends the card's model work: its "part of" pick isn't asked.
    func pickFailed(_ error: Error) {
        let status = StatusCenter.shared.fresh
        modelGaveUp = error is LocalModel.TimedOut
        // A refused vulgar pick: the meanings with nothing chosen and no line, as a word that came alone.
        if error is VulgarPick { phase = .dictionaryOnly(""); return }
        phase = error is NoSenseFits ? .dictionaryOnly(status.noPickLine(.noneFit))
            : .failed(status.noPickLine(modelGaveUp ? .timedOut : .unanswered))
    }

    /// The meaning of the word a lone character belongs to arrived (`Opening.partPick`).
    func receivePartOf(_ choice: SenseChoice, senses: [Sense]) {
        partOf?.pinyin = senses[safe: choice.senseNumber - 1]?.pinyin ?? partOf?.pinyin ?? ""
        partOf?.meaning = choice.meaningHere
    }
}
