import Foundation
import Observation

/// A highlighted phrase: a translation on top, then each word with its meaning in this
/// passage. The card opens at once; the translation streams in, then the words fill in
/// from the top as the model chooses them (see `PhrasePrep`).
@MainActor
@Observable
package final class PhraseState {
    package let selection: Selection
    package nonisolated let tokens: [PhraseToken]
    package let senses: [Int: [Sense]]
    /// Each word's everyday sense, shown when nothing else picks one.
    private let everyday: [Int: Int]
    /// Each row's fixed line (`GrammarWords.entry`), worked out once: rows ask for it on every render,
    /// and for 的 and 了 it reads the dictionary and the split.
    private let grammarEntries: [Int: GrammarWord]
    /// Words with a character of more than one everyday reading: the ones a voice can misread (`speech`).
    private let manyReadings: Set<Int>
    /// Rows line up with the translation once it's whole: aligning on every streamed word
    /// re-read the whole translation per word and could flip a row's meaning mid-stream.
    package var translation: String? { didSet { if !streaming { alignToTranslation() } } }
    @ObservationIgnored private var streaming = false
    /// The translation once it is whole. A card closed while it streamed has only its start,
    /// which History never keeps.
    package var finishedTranslation: String? { streaming ? nil : translation }
    /// A translation is streaming in and isn't whole yet.
    package var translationStreaming: Bool { streaming && translation != nil }
    @ObservationIgnored private var alignedTo: String?
    /// For each word, the sense that agrees with the translation (until the model has chosen).
    var translationSense: [Int: Int] = [:]
    package var translationError: String?
    package var expanded: Int?
    package var choices: [Int: SenseChoice] = [:]
    package var choosing: Set<Int> = []
    package var failures: [Int: String] = [:]
    /// Rows opened out to every meaning.
    package var showingAll: Set<Int> = []
    /// True while the model is still picking the words' senses; those rows show a placeholder.
    package var resolving = false
    /// Words whose meaning the reader picked; a model answer arriving later doesn't replace it.
    @ObservationIgnored private(set) var userPicked: Set<Int> = []
    /// The model's own answers, kept so the reader can go back to them.
    private(set) var suggested: [Int: SenseChoice] = [:]
    @ObservationIgnored package var onLayoutChange: () -> Void = {}
    /// Said under the translation when the text is not Mandarin (`TextKind.phraseLine`).
    package var kindLine: String? { selection.origin.kind.phraseLine }

    /// The word's fixed line, if it has one (see `GrammarWords`).
    package func grammarEntry(_ token: PhraseToken) -> GrammarWord? { grammarEntries[token.id] }

    /// The same, while the row still shows that line: picking a definition replaces it.
    package func grammar(_ token: PhraseToken) -> GrammarWord? {
        userPicked.contains(token.id) ? nil : grammarEntry(token)
    }

    package func pick(_ token: PhraseToken, sense index: Int) {
        guard let list = senses[token.id], list.indices.contains(index) else { return }
        // Clicking the meaning already shown changes nothing.
        guard grammar(token) != nil || shownSense(token) != index else { return }
        if grammarEntry(token) == nil, suggestedSense(token) == index {
            useSuggested(token)
            return
        }
        userPicked.insert(token.id)
        choices[token.id] = SenseChoice(senseNumber: index + 1, meaningHere: headlineGloss(list[index]))
        onLayoutChange()
    }

    /// The sense the row showed before the reader picked: the model's, else the one that fits
    /// the translation, else the everyday one.
    private func suggestedSense(_ token: PhraseToken) -> Int {
        suggested[token.id].map { $0.senseNumber - 1 } ?? translationSense[token.id] ?? everyday[token.id] ?? 0
    }

    /// Whether the reader has moved this row away from its suggested meaning.
    package func canUseSuggested(_ token: PhraseToken) -> Bool {
        guard userPicked.contains(token.id) else { return false }
        return grammarEntry(token) != nil || shownSense(token) != suggestedSense(token)
    }

    /// The meaning `useSuggested` goes back to, for its button.
    package func suggestedMeaning(_ token: PhraseToken) -> String? {
        if let entry = grammarEntry(token) { return entry.summary }
        if let answer = suggested[token.id] { return answer.meaningHere }
        return (senses[token.id] ?? [])[safe: suggestedSense(token)].map(headlineGloss)
    }

    /// Back to the model's answer, with its own wording. Without one yet, the row falls back
    /// to its default and takes the answer when it arrives.
    package func useSuggested(_ token: PhraseToken) {
        userPicked.remove(token.id)
        choices[token.id] = suggested[token.id]
        onLayoutChange()
    }

    package init(selection: Selection, dict: CEDict) {
        self.selection = selection
        let tokens = Segmenter.phrase(selection.range, in: selection.passage, dict: dict)
        self.tokens = tokens
        var senses: [Int: [Sense]] = [:], everyday: [Int: Int] = [:]
        for t in tokens {
            senses[t.id] = dict.senses(for: t.text)
            everyday[t.id] = dict.everydayIndex(for: t.text, in: senses[t.id] ?? [])
        }
        self.senses = senses
        self.everyday = everyday
        var entries: [Int: GrammarWord] = [:]
        for t in tokens where !(senses[t.id] ?? []).isEmpty {
            guard let entry = GrammarWords.entry(t.text, in: selection.passage, at: t.range.lowerBound, dict: dict) else { continue }
            // Japanese or Cantonese text: a Chinese surname reading would be a guess.
            if entry.isName && !selection.origin.kind.picksMeanings { continue }
            entries[t.id] = entry
        }
        grammarEntries = entries
        manyReadings = Set(tokens.filter { t in t.text.contains { Reading.many(dict.senses(for: String($0))) } }.map(\.id))
    }

    /// Takes the senses chosen up front; the reader's own picks stay.
    package func apply(_ picks: [Int: SenseChoice]) {
        for (id, choice) in picks {
            suggested[id] = choice
            if !userPicked.contains(id) { choices[id] = choice }
        }
        resolving = false
        onLayoutChange()
    }

    /// Follows a phrase's prepared work as it streams in: the translation, then each word.
    package func follow(_ prep: PhrasePrep) {
        prep.onChange = { [weak self, weak prep] in
            guard let self, let prep else { return }
            self.sync(prep)
        }
        sync(prep)
    }

    @ObservationIgnored private var layoutPending = false
    /// The card's work gave up on the reading model (a request timed out): opening a row
    /// doesn't ask it again.
    @ObservationIgnored private var modelGaveUp = false
    private func sync(_ prep: PhrasePrep) {
        streaming = !prep.translationDone
        if translation != prep.translation { translation = prep.translation }
        if prep.translationDone { alignToTranslation() }
        if prep.translationDone, prep.translation == nil { translationError = prep.translationError }
        for (id, choice) in prep.picks where suggested[id] == nil { suggested[id] = choice }
        for (id, choice) in prep.picks where choices[id] == nil && !userPicked.contains(id) {
            CardMotion.animate { choices[id] = choice }
        }
        for (id, why) in prep.misses where failures[id] == nil { failures[id] = why }
        modelGaveUp = prep.gaveUp
        if resolving != !prep.done { CardMotion.animate { resolving = !prep.done } }
        // Streaming updates come in quickly; resize the card at most every 80 ms.
        guard !layoutPending else { return }
        layoutPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.layoutPending = false
            self?.onLayoutChange()
        }
    }

    /// Whether this row shows a dictionary-order guess because no pick could be made.
    package func isGuess(_ token: PhraseToken) -> Bool { failures[token.id] != nil && choices[token.id] == nil }

    /// Whether this row is still waiting for its sense (its gloss and pinyin aren't final yet).
    /// A row already told it gets no pick isn't waiting again while later rows are picked.
    package func pending(_ token: PhraseToken) -> Bool {
        resolving && choices[token.id] == nil && failures[token.id] == nil && (senses[token.id]?.count ?? 0) > 1 && grammarEntry(token) == nil
    }

    /// Words worth asking the model about: those with more than one dictionary sense
    /// (other than those with a fixed line).
    package static func ambiguous(_ tokens: [PhraseToken], in passage: [Character], dict: CEDict) -> [PhraseToken] {
        tokens.filter { SenseChooser.settle($0.text, at: $0.range, in: passage, senses: dict.senses(for: $0.text)).startsPick }
    }

    /// Chooses the in-context sense of every ambiguous word at once, so the card opens with
    /// each row already resolved instead of changing when the reader opens it.
    /// Words left without a pick are passed to `onMiss` with why, so their rows show the
    /// dictionary-order guess as a guess.
    /// `rows`: the rows (positions in `tokens`) the card wants picks for: the ones it shows
    /// (`ModelPolicy.rowLimit`), then more when it shows more (`PhrasePrep.extend`). Nil: all.
    /// The words are grouped into requests exactly as when all are asked, and a request is
    /// made when its first word is in `rows`. So a row's pick doesn't depend on how many rows
    /// were asked for (which words share a request moves picks), no request is made twice,
    /// and the last request may pick a few words past the rows.
    /// The reading model is given up on for the card once a request of it has timed out: the
    /// requests after it would wait as long again, each on its own clock. `asking` false: an
    /// earlier request of the card's timed out (its translation, or the rows before), so
    /// nothing is asked and the rows say the model didn't answer. A timeout here calls
    /// `onGiveUp`, and the rows still to come say the same.
    package static func resolve(_ tokens: [PhraseToken], in passage: [Character], dict: CEDict, translation: String? = nil,
                        rows: Range<Int>? = nil, asking: Bool = true,
                        onPick: @MainActor (Int, SenseChoice) -> Void = { _, _ in },
                        onMiss: @MainActor (Int, String) -> Void = { _, _ in },
                        onGiveUp: @MainActor () -> Void = {}) async -> [Int: SenseChoice] {
        var out: [Int: SenseChoice] = [:]
        var noFit: Set<Int> = []
        let position = Dictionary(tokens.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func wanted(_ t: PhraseToken) -> Bool { rows.map { $0.contains(position[t.id] ?? 0) } ?? true }
        // The words the model is asked about. A cue or a position rule settles the others here.
        var words: [PhraseToken] = []
        for t in tokens {
            switch SenseChooser.settle(t.text, at: t.range, in: passage, senses: dict.senses(for: t.text), tokens: tokens) {
            case .rule(let choice):
                guard wanted(t) else { break }
                out[t.id] = choice
                onPick(t.id, choice)
            case .ask: words.append(t)
            case .noSenses, .grammar, .only, .alone: break
            }
        }
        // Cues and rules need no model; the rest does.
        guard SenseChooser.canChoose else { return out }
        // The words of the requests made this time: the ones that get a pick or a reason.
        var asked: [PhraseToken] = []
        /// Words whose pick came before their request ended.
        var streamed: Set<Int> = []
        var refused: Set<Int> = []   // a vulgar sense picked (`SenseChooser.refusesPick`): the row keeps its guess, with no line
        func reportMisses(_ why: AppStatus.NoPick = .unanswered) {
            let status = StatusCenter.shared.fresh
            for t in asked where out[t.id] == nil && !streamed.contains(t.id) && !refused.contains(t.id) { onMiss(t.id, status.noPickStatus(noFit.contains(t.id) ? .noneFit : why)) }
        }
        guard let lo = words.first?.range.lowerBound, let hi = words.last?.range.upperBound else { return out }
        // The local model takes them all in one streamed request (in chunks, to stay inside its
        // context window): Ollama answers one request at a time, so word-by-word calls queue.
        if await LocalModel.isAvailable() {
            var sentence = Segmenter.context(for: lo..<hi, in: passage).sentence
            // Mark the selection when it's part of a longer sentence, or the rest can pull the
            // words off their sense (a list earlier in the sentence made 再等三天's 等 "by the time").
            var selectionMarked = false
            if let a = tokens.first?.range.lowerBound, let b = tokens.last?.range.upperBound {
                let span = Segmenter.context(for: a..<b, in: passage)
                if span.sentence.count - span.word.count > 1 {
                    sentence = span.markedSentence
                    selectionMarked = true
                }
            }
            // 8 words a request. Where the policy's first request is smaller, the first eight
            // go in two: the first few alone, so their rows show sooner, then the rest of the
            // eight (unless that would be a single word). The requests after are the same
            // either way.
            let first = ModelPolicy.current.firstPick
            var sizes = (1..<8).contains(first) && words.count > first + 1 ? [first, 8 - first] : []
            var chunks: [[PhraseToken]] = []
            var start = 0
            while start < words.count {
                chunks.append(Array(words[start..<min(start + (sizes.isEmpty ? 8 : sizes.removeFirst()), words.count)]))
                start += chunks.last!.count
            }
            chunks.removeAll { !wanted($0[0]) }
            // Nothing of these rows starts a request: their words were asked with earlier rows.
            if chunks.isEmpty { return out }
            asked = chunks.flatMap { $0 }
            guard asking else { reportMisses(.timedOut); return out }
            var answered = false
            for chunk in chunks {
                let lists = chunk.map { (word: $0.text, senses: dict.senses(for: $0.text).forModel) }
                func choice(_ i: Int, _ n: Int) -> SenseChoice {
                    let c = SenseChoice(senseNumber: n, meaningHere: headlineGloss(lists[i].senses[n - 1]))
                    return lists[i].word == "得" ? PhraseState.correctedDe(c, senses: lists[i].senses, at: chunk[i], in: tokens) : c
                }
                let picks: [Int?]
                do {
                    picks = try await LocalModel.chooseAll(passage: sentence, selectionMarked: selectionMarked, words: lists,
                                                           onPick: { i, n in
                        if SenseChooser.refusesPick(lists[i].word, lists[i].senses[safe: n - 1]) { refused.insert(chunk[i].id); return }
                        streamed.insert(chunk[i].id); onPick(chunk[i].id, choice(i, n))
                    })
                } catch is LocalModel.TimedOut {
                    // No request after this one, nor a word at a time: the rows not picked say why.
                    onGiveUp()
                    reportMisses(.timedOut)
                    return out
                } catch {
                    // A newer card cancelled this one: nothing more is asked, and no row is told why.
                    if error is CancellationError || Task.isCancelled { return out }
                    continue
                }
                answered = true
                for (i, n) in picks.enumerated() {
                    if let n, SenseChooser.refusesPick(lists[i].word, lists[i].senses[safe: n - 1]) { refused.insert(chunk[i].id) }
                    else if let n { out[chunk[i].id] = choice(i, n) } else { noFit.insert(chunk[i].id) }
                }
            }
            // Only when the model answered: words settled by cues or rules above don't count.
            if answered || ProcessInfo.processInfo.environment["LONGYAN_BATCH_ONLY"] == "1" {
                reportMisses()
                return out
            }
            words = asked
        } else {
            // Apple's model takes a word at a time, so the rows' own words are all there is to ask.
            words.removeAll { !wanted($0) }
        }
        words.removeAll { out[$0.id] != nil }
        asked = words
        // Apple's model: one word at a time, concurrently. Answers are passed on in reading
        // order (each once the words before it are in), so the rows still fill in from the top.
        return await withTaskGroup(of: (Int, SenseChoice?).self) { group in
            for t in words {
                let list = dict.senses(for: t.text)
                // This model misreads grammar words (地 "-ly", 我过春节 as a past marker), and their
                // position usually settles them. Next, a sense the translation agrees with beats
                // its guess (他才三岁 "only three years old" settles 才). Neither needs a model
                // call. Words with notes stay with the model: "passed away" isn't 走 "to go away".
                let settled = grammarSense(t, tokens: tokens, passage: passage, senses: list)
                    ?? (list.contains { NotesStore.hasExactNote(t.text, $0) } ? nil
                        : translation.flatMap { SenseChooser.senseMatching(translation: $0, senses: list, word: t.text) })
                if let settled {
                    let choice = SenseChoice(senseNumber: settled + 1, meaningHere: headlineGloss(list[settled]))
                    group.addTask { (t.id, choice) }
                    continue
                }
                group.addTask {
                    (t.id, try? await SenseChooser.choose(for: Segmenter.context(for: t.range, in: passage), senses: list))
                }
            }
            var arrived: [Int: SenseChoice?] = [:]
            var next = 0
            for await (id, choice) in group {
                arrived[id] = .some(choice)
                while next < words.count, let ready = arrived[words[next].id] {
                    if let ready { out[words[next].id] = ready; onPick(words[next].id, ready) }
                    next += 1
                }
            }
            reportMisses()
            return out
        }
    }

    /// Common measure words, for telling 一个 "one" from 一看 "as soon as".
    private nonisolated static let measureWords: Set<Character> = Set("个只条张本件次天年位种块把双份些点辆家所头匹台封首部句场间" + "個隻條張種塊雙點輛頭臺場間")

    /// Words before 得 that make it děi "have to", not the particle after a verb: adverbs and
    /// modals (还得等, 就得走, 必须得去) and subjects missing from the pronoun list (这得花钱, 大家得来).
    nonisolated static let deiBefore: Set<String> = [
        "还", "就", "也", "都", "又", "才", "总", "只", "可", "非", "更", "却", "真", "再", "必", "准", "该", "先", "便",
        "必须", "一定", "总是", "还是", "肯定", "应该", "也许", "恐怕", "大概", "终究", "迟早", "早晚", "最好", "势必",
        "这", "那", "这个", "那个", "这些", "那些", "大家", "咱", "咱们", "您", "谁", "自己", "人家", "别人",
        "還", "總", "卻", "必須", "總是", "還是", "應該", "終究", "遲早", "勢必", "這", "這個", "那個", "這些", "咱們", "別人",
    ]

    /// Words after 得 that start a description: 跑得很快, 累得不行, 好得不得了.
    nonisolated static let describingAfterDe: Set<String> = [
        "很", "太", "非常", "不", "真", "特别", "这么", "那么", "更", "挺", "十分", "极", "有点", "比较", "最", "多",
        "不行", "不错", "不得了", "要命", "要死", "這麼", "那麼", "特別", "有點", "比較",
    ]

    /// Subjects before which 着, 过 and 得 are verbs, not particles: 他得了感冒, 我得走了, 我过春节.
    nonisolated static let pronouns: Set<String> = ["我", "你", "他", "她", "它", "我们", "你们", "他们", "她们", "我們", "你們", "他們", "她們"]

    /// What the words around 得 say about the particle de ("links a verb to how it is done"). True
    /// when a verb or describing word comes before it and a description after (跑得很快); false
    /// only when the word before it rules it out: a pronoun, adverb or subject (我得走了,
    /// 就得当即验货, 老师得去开会); nil otherwise: a gloss doesn't always show a verb (病得起不来床: 病 is listed
    /// as "illness"), and a selection that starts at 得 has no word before it. Parts of
    /// speech come from the glosses (`PartOfSpeech.resolved`), the same on the Mac and Windows.
    /// The phrase rule settles de only on true; a model's de is turned into děi only on false.
    nonisolated static func deEvidence(before: String?, after: String?) -> Bool? {
        if let before, pronouns.contains(before) || deiBefore.contains(before) { return false }
        guard let dict = CEDict.current else { return nil }
        func part(_ word: String) -> PartOfSpeech? {
            dict.senses(for: word).prefix(3).lazy.compactMap { PartOfSpeech.resolved($0.gloss) }.first
        }
        let acts = before.map { [.verb, .adjective].contains(part($0)) } ?? false
        let describes = after.map { describingAfterDe.contains($0) || part($0) == .adjective } ?? false
        if acts && describes { return true }
        // A noun of two or more characters that no sense makes a verb or describing word is a
        // subject: 老师得去开会, 明天得早起. One character says too little (病得起不来床).
        if let before, before.count >= 2 {
            let parts = dict.senses(for: before).compactMap { PartOfSpeech.resolved($0.gloss) }
            if parts.contains(.noun), !parts.contains(.verb), !parts.contains(.adjective) { return false }
        }
        return nil
    }

    /// The words right before and after the token at `i`, when they touch it.
    nonisolated static func neighbours(at i: Int, in tokens: [PhraseToken]) -> (before: String?, after: String?) {
        let before = i > 0 && tokens[i - 1].range.upperBound == tokens[i].range.lowerBound ? tokens[i - 1].text : nil
        let after = i + 1 < tokens.count && tokens[i + 1].range.lowerBound == tokens[i].range.upperBound ? tokens[i + 1].text : nil
        return (before, after)
    }

    /// Whether 得 at `i` sits between a verb or describing word and a description (`deEvidence`).
    nonisolated static func particleDe(at i: Int, in tokens: [PhraseToken]) -> Bool {
        let n = neighbours(at: i, in: tokens)
        guard n.before != nil, n.after != nil else { return false }
        return deEvidence(before: n.before, after: n.after) == true
    }

    /// A model's pick of the particle de for 得 where the words around it rule that out
    /// (`deEvidence` false: 就得当即验货, 我得走了): the děi "to have to" sense instead. The prompt is
    /// unchanged; this reads only the pick. Mixed evidence keeps the model's pick.
    package nonisolated static func correctedDe(_ choice: SenseChoice, senses: [Sense], at token: PhraseToken, in tokens: [PhraseToken]) -> SenseChoice {
        guard token.text == "得", senses[safe: choice.senseNumber - 1]?.gloss.hasPrefix("structural particle") == true,
              let i = tokens.firstIndex(where: { $0.range == token.range }) else { return choice }
        let n = neighbours(at: i, in: tokens)
        guard deEvidence(before: n.before, after: n.after) == false,
              let dei = senses.firstIndex(where: { $0.pinyin == "dei3" }) else { return choice }
        return SenseChoice(senseNumber: dei + 1, meaningHere: headlineGloss(senses[dei]))
    }

    /// The sense of a grammar word, when its position gives it away.
    nonisolated static func grammarSense(_ t: PhraseToken, tokens: [PhraseToken], passage: [Character], senses: [Sense]) -> Int? {
        func index(_ prefix: String) -> Int? { senses.firstIndex { $0.gloss.hasPrefix(prefix) } }
        let i = tokens.firstIndex { $0.id == t.id } ?? 0
        let previous = i > 0 && tokens[i - 1].range.upperBound == t.range.lowerBound ? tokens[i - 1].text : nil
        // After a pronoun these are verbs: 他得了感冒, 我得走了, 我过春节.
        let afterVerb = previous != nil && !pronouns.contains(previous!)
        let atEnd = t.range.upperBound >= passage.count || !(isCJK(passage[t.range.upperBound]) || passage[t.range.upperBound].isLetter)
        let next = t.range.upperBound < passage.count ? passage[t.range.upperBound] : nil
        let before = t.range.lowerBound > 0 ? passage[t.range.lowerBound - 1] : nil
        let numerals: Set<Character> = ["一", "二", "两", "三", "四", "五", "六", "七", "八", "九", "十", "几", "数", "百", "千", "万", "兩", "幾", "數", "萬"]
        switch t.text {
        // Alone (not in 和平, 和气 …) it joins things: 我和你, 安抚和平衡. 和了 is the game sense.
        case "和" where next != "了": return index("(joining two nouns)")
        // 一两个, 一个, 一次: the number. (一进门 "as soon as" is left to the model.)
        case "一" where next.map { numerals.contains($0) || measureWords.contains($0) } ?? false: return index("one")
        case "百" where before.map(numerals.contains) ?? false: return index("hundred")
        case "千" where before.map(numerals.contains) ?? false: return index("thousand")
        case "万" where before.map(numerals.contains) ?? false, "萬" where before.map(numerals.contains) ?? false:
            return index("ten thousand")
        case "地": return index("structural particle")
        // 跑得快, 说得很好: only between a verb or describing word and a description. Anything else
        // (老师得去开会, 明天得早起, 我还得等, 他得了奖) is left to the model, which reads děi and dé.
        case "得" where afterVerb && !atEnd && passage[t.range.upperBound] != "了" && !deiBefore.contains(previous!)
                         && particleDe(at: i, in: tokens):
            return index("structural particle")
        case "过" where afterVerb, "過" where afterVerb: return index("(experienced action marker)")
        case "着" where afterVerb: return index("aspect particle")
        // In simplified 著 is zhù (他著有三本书); only traditional writes the particle that way.
        case "著" where afterVerb && chineseScript(of: String(passage)) == .traditional: return index("aspect particle")
        default: return nil
        }
    }

    private func alignToTranslation() {
        guard let translation, translation != alignedTo else { return }
        alignedTo = translation
        for t in tokens where grammarEntry(t) == nil {
            if let list = senses[t.id], let i = SenseChooser.senseMatching(translation: translation, senses: list, word: t.text) {
                translationSense[t.id] = i
            }
        }
    }

    /// The gloss to show on a word's row: the meaning the model chose, else the one that fits
    /// the translation, else the first. The row's gloss is always the dictionary wording of the meaning the row shows, so it
    /// only changes when that meaning changes (a pick, or the model choosing a different
    /// sense), never just because the row was opened. The model's own in-context wording is
    /// shown inside the open row instead (`meaningHere`).
    package func gloss(_ token: PhraseToken) -> String {
        if let grammar = grammar(token) { return grammar.summary }
        let list = senses[token.id] ?? []
        guard let i = shownSense(token), list.indices.contains(i) else { return shortGloss(list) }
        return shortGloss([list[i]])
    }

    /// Index of the sense the row shows: the reader's or model's choice, else the one that
    /// fits the translation, else the everyday one (sense-everyday.tsv).
    package func shownSense(_ token: PhraseToken) -> Int? {
        if let grammar = grammar(token) { return senses[token.id]?.firstIndex { $0.pinyin == grammar.reading } ?? 0 }
        if let c = choices[token.id] { return c.senseNumber - 1 }
        if let i = translationSense[token.id] { return i }
        return (senses[token.id] ?? []).isEmpty ? nil : everyday[token.id] ?? 0
    }

    /// The reading the row shows: its fixed line's (a surname's 单 is Shàn, a reading no sense
    /// has), else the shown sense's.
    package func pinyin(_ token: PhraseToken) -> String {
        if let grammar = grammar(token) { return grammar.reading }
        return (senses[token.id] ?? [])[safe: shownSense(token) ?? 0]?.pinyin ?? ""
    }

    /// The model's wording for this word in this passage, when it adds something to the gloss.
    package func meaningHere(_ token: PhraseToken) -> String? {
        guard let c = choices[token.id], !userPicked.contains(token.id), !c.viaTranslation else { return nil }
        let text = c.meaningHere.lowercased()
        // Only when it says something the dictionary wording doesn't already
        // ("Ming Dynasty" adds nothing to "Ming Dynasty (1368-1644)").
        let list = senses[token.id] ?? []
        let full = shownSense(token).flatMap { list[safe: $0] }.map { Gloss.readable($0.gloss).lowercased() } ?? ""
        if full.contains(text) || text.contains(headlineGloss(list[safe: shownSense(token) ?? 0] ?? Sense(pinyin: "", gloss: "")).lowercased()) {
            return nil
        }
        return c.meaningHere
    }

    /// The prewritten note for the sense this word currently shows, if any: its sense note, else a
    /// usage note, which needs a settled sense as on the word card: a pick (the model's, a rule's or
    /// the reader's) or the word's only meaning. A guess in dictionary order, the translation's
    /// sense, a fixed line (的) or a row the model is re-asked about counts as nothing chosen.
    package func note(_ token: PhraseToken) -> StoredNote? {
        if grammar(token)?.isName == true { return nil }   // a surname: the ordinary use's note would mislead
        let list = senses[token.id] ?? []
        let sense = shownSense(token).flatMap { list[safe: $0] }
        if let n = NotesStore.note(token.text, sense) { return n }
        let picked = choices[token.id] != nil && (userPicked.contains(token.id) || !choosing.contains(token.id))
        // Japanese or Cantonese text: the Mandarin usage of the same characters would mislead.
        guard selection.origin.kind.picksMeanings else { return nil }
        let only = list.count == 1 && grammarEntry(token) == nil
        return UsageNotes.note(token.text, sense: picked || only ? sense : nil, senses: list, in: selection.passage, at: token.range.lowerBound)
    }

    /// Whether opening the row shows anything the row doesn't: other meanings, a note, the
    /// model's own wording, or why it's a guess. A word with one meaning and nothing else doesn't open.
    package func canOpen(_ token: PhraseToken) -> Bool {
        // A surname row opens even on a one-meaning character, to show 李's "plum".
        (senses[token.id]?.count ?? 0) > 1 || grammar(token)?.isName == true || note(token) != nil || meaningHere(token) != nil
            || failures[token.id] != nil || pending(token)
    }

    package func toggle(_ token: PhraseToken) {
        expanded = expanded == token.id ? nil : token.id
        defer { onLayoutChange() }
        guard expanded == token.id, !resolving, !modelGaveUp, choices[token.id] == nil, !choosing.contains(token.id),
              let list = senses[token.id], SenseChooser.canChoose, selection.origin.kind.picksMeanings else { return }
        // A cue's answer comes back from `choose` without a model call, as before. The position
        // rules aren't asked here (no `tokens`): `resolve` has applied them already.
        guard SenseChooser.settle(token.text, at: token.range, in: selection.passage, senses: list).startsPick else { return }
        choosing.insert(token.id)
        Task {
            do {
                let choice = try await SenseChooser.choose(
                    for: Segmenter.context(for: token.range, in: selection.passage), senses: list)
                suggested[token.id] = choice
                failures[token.id] = nil
                if !userPicked.contains(token.id) {
                    CardMotion.animate { choices[token.id] = choice }
                }
            } catch {
                failures[token.id] = StatusCenter.shared.fresh.noPickStatus(.unanswered)
            }
            choosing.remove(token.id)
            onLayoutChange()
        }
    }
}

package let particleWords: Set<String> = ["的", "了", "和", "是", "在", "也", "都", "就", "与", "或", "但", "而", "对", "于",
                                  "把", "被", "让", "给", "从", "到", "着", "过", "吗", "呢", "吧", "啊", "嗯", "呀", "地", "得",
                                  // the same in traditional
                                  "與", "對", "於", "讓", "給", "從", "過", "嗎"]

package extension PhraseState {
    /// What Copy puts on the clipboard: the highlighted text.
    var copyText: String { selection.text }

    /// What Listen says: the highlighted text. With it, the text in pieces (`SpeechPlan.pieces`):
    /// each word a voice can misread carries its row's reading (他长得很高: 长得 as zhang3 de5;
    /// the voice alone says cháng), once that reading is settled: the word has one reading, or
    /// a fixed line, or a pick. A voice makes the same tone changes for pinyin as for characters
    /// (你 hao3 is said like 你好), except after 一 and 不, so a word after those carries none.
    /// None on Japanese or Cantonese text: the rows' readings are guesses there.
    var speech: SpeechPlan {
        let passage = selection.passage, range = selection.range
        guard selection.origin.kind == .mandarin || selection.origin.kind == .mixed else { return SpeechPlan(text: selection.text, help: "Listen") }
        var pieces: [SpeechPiece] = [], at = range.lowerBound
        func plain(_ text: String) {
            guard !text.isEmpty else { return }
            if let last = pieces.last, last.pinyin == nil { pieces[pieces.count - 1] = SpeechPiece(text: last.text + text, pinyin: nil) }
            else { pieces.append(SpeechPiece(text: text, pinyin: nil)) }
        }
        for t in tokens where t.range.lowerBound >= at && t.range.upperBound <= range.upperBound {
            plain(String(passage[at..<t.range.lowerBound]))
            at = t.range.upperBound
            let before = t.range.lowerBound > 0 ? passage[t.range.lowerBound - 1] : " "
            // Not a lone neutral-tone particle (的 de, 了 le, 吗 ma): the voice reads those right,
            // and there is one in most sentences.
            if manyReadings.contains(t.id), before != "一", before != "不", let said = spoken(t), !(t.text.count == 1 && said.hasSuffix("5")) {
                pieces.append(SpeechPiece(text: t.text, pinyin: said))
            } else {
                plain(t.text)
            }
        }
        plain(String(passage[at..<range.upperBound]))
        return SpeechPlan(text: selection.text, help: "Listen", pieces: pieces.contains { $0.pinyin != nil } ? pieces : [])
    }

    /// The row's reading as a voice is given it, when the row's reading is settled.
    private func spoken(_ token: PhraseToken) -> String? {
        let list = senses[token.id] ?? []
        let one = list.dropFirst().allSatisfy { Reading.same($0.pinyin, list[0].pinyin, neutralMatchesAny: false) }
        guard !list.isEmpty, one || grammar(token) != nil || choices[token.id] != nil else { return nil }
        let reading = pinyin(token)
        return token.text.count == 1 ? Reading.spoken(reading) : Reading.spoken(reading, word: token.text)
    }

    /// What Add to Anki adds: the phrase and its translation, once the translation is whole.
    /// The phrase and its translation; the meaning is empty while it's still coming, and
    /// there's no note if the translation failed.
    var ankiNote: AnkiNote? {
        guard translationError == nil else { return nil }
        guard !streaming, let translation, !translation.isEmpty else { return AnkiNote(chinese: selection.text, meaning: "") }
        return AnkiNote(chinese: selection.text, meaning: translation)
    }
}

/// The work behind a phrase card, started as soon as the text is selected so it's usually
/// done or well along by the time the reader clicks: first the translation (streamed), then
/// every word's sense, streamed in order so the rows fill in from the top.
@MainActor
package final class PhrasePrep {
    let text: String
    let passage: [Character]
    private(set) var translation: String?
    private(set) var translationDone = false
    private(set) var translationError: String?
    private(set) var picks: [Int: SenseChoice] = [:]
    /// Words left without a pick, with why.
    private(set) var misses: [Int: String] = [:]
    /// A request of this card's timed out: nothing more is asked of the model for it.
    package private(set) var gaveUp = false
    package private(set) var done = false
    package private(set) var translationMs = 0
    /// Called after every piece of progress.
    var onChange: () -> Void = {}
    /// The first work, then one task for each time the card showed more rows; each waits for
    /// the one before it.
    private var tasks: [Task<Void, Never>] = []
    private var task: Task<Void, Never>? { tasks.last }
    private let tokens: [PhraseToken]
    private let dict: CEDict
    private let picksMeanings: Bool
    /// The rows whose words have been asked about, or will be by the work under way: at first
    /// the rows a card shows.
    package private(set) var rows: Range<Int>

    package init(_ selection: Selection, dict: CEDict) {
        text = selection.text
        passage = selection.passage
        let tokens = Segmenter.phrase(selection.range, in: selection.passage, dict: dict)
        self.tokens = tokens
        self.dict = dict
        picksMeanings = selection.origin.kind.picksMeanings
        rows = 0..<min(tokens.count, ModelPolicy.current.rowLimit)
        let first = rows
        // Rows a cue or a position rule settles need no model, and `resolve` gives them the same
        // answer later: they are final from the start, not after the translation.
        if picksMeanings {
            for k in first {
                let t = tokens[k]
                if case .rule(let choice) = SenseChooser.settle(t.text, at: t.range, in: passage, senses: dict.senses(for: t.text), tokens: tokens) {
                    picks[t.id] = choice
                }
            }
        }
        tasks = [Task { [weak self] in await self?.run(selection, rows: first) }]
    }

    private func run(_ selection: Selection, rows first: Range<Int>) async {
        let started = Date()
        // The local model translates slang and idioms far better than Apple's translator;
        // Apple's is the fallback when Ollama isn't running.
        var asked: String?
        if await LocalModel.isAvailable() {
            do {
                asked = try await LocalModel.translate(selection.text, context: Segmenter.translationContext(for: selection.range, in: selection.passage), dict: dict, partial: { [weak self] in self?.translation = $0; self?.onChange() })
            } catch is LocalModel.TimedOut {
                gaveUp = true   // the system's translator below; the rows aren't asked
            } catch is CancellationError {
                return   // stopped, or dropped in the hold-off after memory pressure: not translated another way
            } catch {}
        }
        if let t = asked {
            translation = t
        } else if Task.isCancelled {
            return   // a newer selection replaced this one: no second translation
        } else {
            translation = nil   // a stream that broke off mustn't stay up as the translation
            do { translation = try await Translator.translate(selection.text) }
            catch { translationError = StatusCenter.shared.fresh.noTranslationLine }   // never the error's own text
        }
        translationDone = true
        translationMs = Int(Date().timeIntervalSince(started) * 1000)
        onChange()
        guard !Task.isCancelled else { return }
        // Japanese: the rows keep the dictionary's first meaning. There is none to pick.
        guard selection.origin.kind.picksMeanings else { done = true; onChange(); return }
        await pick(rows: first)
    }

    /// Asks about the words of `rows`, then says the work is done unless more has been asked
    /// for since.
    private func pick(rows asked: Range<Int>) async {
        _ = await PhraseState.resolve(tokens, in: passage, dict: dict, translation: translation, rows: asked, asking: !gaveUp, onPick: { [weak self] id, choice in
            self?.picks[id] = choice
            self?.onChange()
        }, onMiss: { [weak self] id, why in
            self?.misses[id] = why
            self?.onChange()
        }, onGiveUp: { [weak self] in self?.gaveUp = true })
        guard asked.upperBound == rows.upperBound else { return }
        done = true
        onChange()
    }

    /// The card now shows the rows up to `shown`'s end: the words of those not asked about
    /// yet are picked, after whatever is still under way. The reader asked for these, so the
    /// request isn't work on a guess. Rows already asked about aren't asked again.
    package func extend(to shown: Range<Int>) {
        let end = min(shown.upperBound, tokens.count)
        guard end > rows.upperBound, picksMeanings, !(task?.isCancelled ?? true) else { return }
        let more = rows.upperBound..<end
        rows = rows.lowerBound..<end
        let earlier = task
        done = false
        onChange()
        tasks.append(Task { [weak self] in
            await earlier?.value
            guard !Task.isCancelled else { return }
            await self?.pick(rows: more)
        })
    }

    package func matches(_ selection: Selection) -> Bool { selection.text == text && selection.passage == passage }

    package func finished() async {
        while !done, !(task?.isCancelled ?? false), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    package func cancel() { tasks.forEach { $0.cancel() } }
}
