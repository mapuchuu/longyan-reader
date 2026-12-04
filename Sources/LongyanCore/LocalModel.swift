import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking   // URLSession, outside Apple's systems
#endif

/// A sense picker and translator backed by a local Qwen model: run inside the app with
/// llama.cpp when the model file is present (EmbeddedModel), otherwise served by Ollama
/// (http://127.0.0.1:11434) if that's running. Stronger than Apple's on-device 3B model at
/// telling close senses apart; without either, the app falls back to Apple's.
package enum LocalModel {
    package enum Backend { case embedded, ollama }
    /// LONGYAN_BACKEND=ollama forces Ollama (for comparing the two).
    package static var backend: Backend {
        if ProcessInfo.processInfo.environment["LONGYAN_BACKEND"] == "ollama" { return .ollama }
        return EmbeddedModel.modelPath != nil ? .embedded : .ollama
    }

    /// Which model to use: LONGYAN_MODEL, else the "senseModel" default, else qwen3.5:4b.
    /// "apple" turns it off. On the tests the 4B matched the 9B (51/52) with one wrong note
    /// to the 9B's none, at ~0.4 s and 2.9 GB instead of ~0.6 s and 4.5 GB.
    package static var name: String {
        ProcessInfo.processInfo.environment["LONGYAN_MODEL"]
            ?? UserDefaults.standard.string(forKey: "senseModel") ?? "qwen3.5:4b"
    }
    package static let choices: [(id: String, label: String)] = [
        ("qwen3.5:4b", "Qwen 3.5 4B (2.7 GB)"),
        ("apple", "Apple's Model Only"),
    ]

    package static func select(_ id: String) {
        UserDefaults.standard.set(id, forKey: "senseModel")
        lastCheck = nil
    }
    package static var enabled: Bool { name != "apple" }

    private static let endpoint = URL(string: "http://127.0.0.1:11434/api/chat")!

    /// Whether Ollama answers and has the model, checked at most every 30 seconds. Checked
    /// from background tasks and read on the main thread, so the cache sits behind a lock.
    private static let lock = NSLock()
    private static var _lastCheck: (at: Date, ok: Bool)?
    private static var lastCheck: (at: Date, ok: Bool)? {
        get { lock.withLock { _lastCheck } }
        set { lock.withLock { _lastCheck = newValue } }
    }
    /// False where the app runs only its own copy of the model (Windows): no Ollama.
    nonisolated(unsafe) package static var ollamaAllowed = true

    package static func isAvailable() async -> Bool {
        guard enabled else { return false }
        // Too slow (Windows only): as if there were no model, without loading it.
        if !ollamaAllowed && EmbeddedModel.tooSlow {
            lastCheck = (Date(), false); note(EmbeddedModel.emulated ? .needsArm64 : .tooSlow); return false
        }
        if backend == .ollama && !ollamaAllowed { lastCheck = (Date(), false); return false }
        if backend == .embedded {
            let ok = !EmbeddedModel.fileUnloadable
            lastCheck = (Date(), ok); return ok
        }
        if let c = lastCheck, Date().timeIntervalSince(c.at) < 30 { return c.ok }
        var ok = false
        var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!)
        req.timeoutInterval = 2   // a local server answers at once or not at all
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let models = json["models"] as? [[String: Any]] {
            ok = models.contains { ($0["name"] as? String) == name || ($0["model"] as? String) == name }
        }
        lastCheck = (Date(), ok)
        return ok
    }

    /// The last check's answer, without waiting: for deciding at once whether a card can
    /// expect a model pick. The app checks at launch, on Refresh and on each selection.
    static var lastKnownAvailable: Bool { enabled && lastCheck?.ok == true }

    /// Loads the model in the background (Ollama unloads it after five idle minutes), so a
    /// lookup that follows soon doesn't wait several seconds. Called when Chinese text is
    /// selected, while the reader moves to click.
    private static var _lastWarmUp: Date?
    package static func warmUp() {
        guard enabled else { return }
        guard ollamaAllowed || !EmbeddedModel.tooSlow else { return }
        if backend == .embedded {
            // A pick's instructions, then a translation's (where the policy primes them).
            // (Whether the load worked comes back through the model's state: `modelChanged`.)
            EmbeddedModel.shared.warmUp(systems: [chooseAllInstructions, translationInstructions + (promptV2 ? " " + keepWords : "")])
            return
        }
        guard ollamaAllowed else { return }
        let due = lock.withLock {
            if let last = _lastWarmUp, Date().timeIntervalSince(last) < 60 { return false }
            _lastWarmUp = Date()
            return true
        }
        guard due else { return }
        Task.detached(priority: .utility) {
            guard await isAvailable() else { return }
            var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/generate")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "model": name, "keep_alive": "5m", "options": ["num_ctx": 2048],
            ])
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    // MARK: Whether the built-in model works

    /// Why the built-in model can't run, as last seen: its file wouldn't load, or there was no
    /// memory for a context (the model tries again a minute later). Nil when it worked or
    /// hasn't been tried. Or this PC is too slow for it (Windows only), so it's never loaded;
    /// or it's an ARM PC running the x64 app, which needs the ARM version for the model.
    package enum Problem: String, Sendable {
        case unloadable, noMemory = "no-memory", tooSlow = "too-slow", needsArm64 = "needs-arm64"
        /// Why cards use dictionary order, when it's the PC.
        package var reason: String? {
            switch self {
            case .tooSlow: return "this PC is too slow for the reading model"
            case .needsArm64: return "the reading model needs the ARM version of Longyan Reader"
            default: return nil
            }
        }
    }
    private static var _problem: Problem?
    package static var problem: Problem? { lock.withLock { _problem } }
    /// Told of each change of `problem`, on any thread. Set by the Windows bridge.
    nonisolated(unsafe) package static var problemChanged: (@Sendable (Problem?) -> Void)?

    /// After a new download: forget the last problem, without telling.
    package static func forgetProblem() { lock.withLock { _problem = nil } }

    private static func note(_ p: Problem?) {
        let changed = lock.withLock { () -> Bool in
            // It answered or loaded, or failed in some other way: the last timeout isn't the reason now.
            setTimedOut(false)
            guard _problem != p else { return false }
            _problem = p
            _flagChanges += 1
            return true
        }
        // A file that won't load stays that way: cards stop waiting for it.
        if p == .unloadable { lastCheck = (Date(), false) }
        if changed { problemChanged?(p) }
    }

    /// A request to the built-in model failed: was it the load?
    private static func note(_ error: Error) {
        // A failure that isn't a timeout or a cancel is the reason now, not an earlier timeout.
        if !(error is TimedOut), !(error is CancellationError) { lock.withLock { setTimedOut(false) } }
        let e = error as NSError
        guard e.domain == "LongyanReader", e.code == 7 else { return }
        if EmbeddedModel.fileUnloadable || e.localizedDescription.contains("couldn't load") { note(.unloadable) }
        else if e.localizedDescription.contains("couldn't create a context") { note(.noMemory) }
    }

    // MARK: The model's state, into the app's status

    /// What the status last heard of the model: loading, a failed load's problem, or neither.
    private static var _modelFact = ""

    /// Called by the built-in model at each change of its state, on its queue. A load that
    /// failed is noted as the problem it is (a damaged file, no memory) whoever asked for the
    /// load, a warm-up included; a load that worked clears it. Then the app's status takes the
    /// model's fact again: it says "Loading the reading model…" while a load runs, and the
    /// problem's sentence after one failed (`AppStatus.Model`, `noPickReason`).
    static func modelChanged(_ state: ModelState) {
        let fact: String
        switch state {
        case .loading: fact = "loading"
        case .unloaded(.failed(let p)): fact = p.rawValue
        default: fact = ""
        }
        let before = lock.withLock { () -> String in
            let old = _modelFact
            _modelFact = fact
            return old
        }
        if case .unloaded(.failed(let p)) = state { note(p) }
        if case .unloaded(.pressure) = state { Task { @MainActor in CardWork.shared.modelLetGo() } }
        if state == .ready, before == "loading" { note(nil) }
        // The status doesn't tell busy from ready: only these changes reach it.
        guard fact != before else { return }
        Task { @MainActor in StatusCenter.shared.set(model: StatusCenter.shared.fresh.model) }
    }

    // MARK: A model that doesn't answer

    /// A reply was given up on: nothing new came from the built-in model for the policy's
    /// `cardTimeout`.
    package struct TimedOut: Error {}
    private static var _timedOut = false
    /// Changes of `problem` and `timedOut` since the process began, for --card-work.
    private static var _flagChanges = 0
    package static var flagChanges: Int { lock.withLock { _flagChanges } }
    /// Under `lock`.
    private static func setTimedOut(_ on: Bool) {
        if _timedOut != on { _timedOut = on; _flagChanges += 1 }
    }
    /// Whether the latest request to the built-in model was given up on. Its next answer
    /// clears it. A card that got no pick asks this to say why (`AppStatus.NoPick.unanswered`).
    package static var timedOut: Bool { lock.withLock { _timedOut } }

    /// When a reply last gave something.
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var at = Date()
        private var over = false
        func now() { lock.withLock { at = Date() } }
        var age: TimeInterval { lock.withLock { Date().timeIntervalSince(at) } }
        /// True for the first of the two ends to ask: the reply ending, or the time running out.
        func first() -> Bool { lock.withLock { defer { over = true }; return !over } }
    }

    /// `reply`, given up on when nothing new has come from it for the policy's `cardTimeout`:
    /// it then ends with `TimedOut`, and the request behind it is cancelled, which stops the
    /// model's read where a read can be stopped. So no card waits for ever on a model that is
    /// stuck: a word's card, a phrase's rows and its translation all read through here. The
    /// time runs from the request, so it covers a wait in the model's queue and a load too.
    private static func limited<T: Sendable>(_ reply: AsyncThrowingStream<T, Error>) -> AsyncThrowingStream<T, Error> {
        let limit = ModelPolicy.current.cardTimeout
        guard limit.isFinite, limit > 0 else { return reply }
        return AsyncThrowingStream { out in
            let heard = Heard()
            let pump = Task {
                do {
                    for try await piece in reply { heard.now(); out.yield(piece) }
                    if heard.first() { out.finish() }
                } catch { if heard.first() { out.finish(throwing: error) } }
            }
            let watch = Task {
                // Asleep until the time would be up; awake only to find something came meanwhile.
                while true {
                    let left = limit - heard.age
                    if left <= 0 { break }
                    try await Task.sleep(for: .seconds(left))
                }
                // A reply that ended just as the time ran out answered: no timeout.
                guard heard.first() else { return }
                lock.withLock { setTimedOut(true) }
                out.finish(throwing: TimedOut())
                pump.cancel()
            }
            out.onTermination = { _ in pump.cancel(); watch.cancel() }
        }
    }

    /// A noted sense's plain definition (a note's first sentence). Glosses like "objection" or
    /// "rational" are too terse for the model to recognise 有意见 or 这不科学.
    static func noteHint(_ word: String, _ s: Sense) -> String {
        guard NotesStore.hasExactNote(word, s), let note = NotesStore.note(word, s)?.note else { return "" }
        return " (" + hint(of: note) + ")"
    }

    /// The part of a note the model reads: its first sentence.
    static func hint(of note: String) -> String {
        note.split(whereSeparator: { ".?!".contains($0) }).first.map(String.init) ?? note
    }

    /// One sense as a pick's prompt lists it: its number, reading and raw definition, the
    /// note's hint when this sense has one, and its first example. This line is everything a
    /// pick reads about a sense, so longyan-core-check hashes it for every headword (see
    /// `promptLines`): a change here, or in what feeds it, changes what the model reads.
    package static func senseLine(_ word: String, number: Int, _ s: Sense) -> String {
        var line = "  \(number). [\(Pinyin.marked(s.pinyin))] \(s.gloss)" + noteHint(word, s)
        let ex = ExamplesStore.examples(word, s).prefix(1)
        if !ex.isEmpty { line += "  e.g. " + ex.joined(separator: " ") }
        return line
    }

    /// Picks the sense of several words in one passage with a single request. Ollama serves
    /// one request at a time, so this is much quicker than asking word by word; the answer is
    /// just the sense numbers, in order, streamed so each word can be shown as soon as it's
    /// picked (`onPick` gets the word's position in `words` and its 1-based sense number).
    /// A word's pick is nil when the model gave no usable number for it (missing, or outside
    /// the list): that word is left unsettled rather than forced onto a sense.
    package static func chooseAll(passage: String, selectionMarked: Bool = false, words: [(word: String, senses: [Sense])],
                          onPick: @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> [Int?] {
        guard !words.isEmpty else { return [] }
        // Answer time is nearly all output tokens (~14 ms each; reading the prompt is a few
        // tens of ms once cached), so the reply is one plain line, 等=2 和=1, about a third of
        // the tokens of the JSON object below (which Ollama pretty-prints). Writing each word
        // before its number matters: a bare [2, 1] array was as quick but scored 118/140
        // against 130/140 on real reading. The JSON form is the fallback when a line won't parse.
        // (A phrase of six words: 0.86 s → 0.31 s.)
        if ProcessInfo.processInfo.environment["LONGYAN_PICK_FORMAT"] != "keys" {
            do {
                return try await chooseAllOnOneLine(passage: passage, selectionMarked: selectionMarked, words: words, onPick: onPick)
            } catch {
                // A newer card cancelled this one: don't start the longer request too.
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                // Nor when the model gave nothing in the time a card waits: it would wait as long again.
                if error is TimedOut { throw error }
            }
        }
        return try await chooseAllAsJSON(passage: passage, selectionMarked: selectionMarked, words: words, onPick: onPick)
    }

    private static let chooseAllInstructions = """
    You help an English speaker read Chinese. You get a Chinese passage and some of its words, each with numbered dictionary senses. \
    For each word, decide what it means in this passage and give the number of the matching sense. Never invent a sense.
    """

    /// The request's text: the passage, then each word under its label with its numbered senses.
    private static func chooseAllPrompt(_ passage: String, _ selectionMarked: Bool, _ words: [(word: String, senses: [Sense])],
                                        labels: [String]) -> String {
        let blocks = words.enumerated().map { n, w -> String in
            let list = w.senses.enumerated().map { i, s in senseLine(w.word, number: i + 1, s) }
            return "\(labels[n]): \(w.word)\n" + list.joined(separator: "\n")
        }
        return "Passage: \(passage)\n" + (selectionMarked ? "The reader selected the part in 【】.\n" : "")
            + "For each word, give the number of the sense it has in this passage.\n\n" + blocks.joined(separator: "\n\n")
    }

    private static func chooseAllBody(_ user: String, options: [String: Any], format: [String: Any]? = nil) -> [String: Any] {
        var body: [String: Any] = [
            "model": name, "think": false, "options": options, "keep_alive": "5m",
            "messages": [["role": "system", "content": chooseAllInstructions], ["role": "user", "content": user]],
        ]
        if let format { body["format"] = format }
        return body
    }

    private static func unexpected(_ text: String) -> NSError {
        NSError(domain: "LongyanReader", code: 5, userInfo: [NSLocalizedDescriptionKey: "local model: unexpected reply \(text.prefix(200))"])
    }

    /// The one-line form's request and the text before each number of its answer (等=, then  和=).
    private static func oneLineRequest(_ passage: String, _ selectionMarked: Bool,
                                       _ words: [(word: String, senses: [Sense])]) -> (user: String, steps: [String]) {
        let labels = words.indices.map { "w\($0 + 1)" }
        let user = chooseAllPrompt(passage, selectionMarked, words, labels: labels)
            + "\n\nReply on one line with each word and its sense number, in order, like: "
            + words.prefix(2).enumerated().map { "\($1.word)=\($0 + 1)" }.joined(separator: " ")
        return (user, words.enumerated().map { ($0 == 0 ? "" : " ") + $1.word + "=" })
    }

    /// The JSON form's request, its keys, and the text before each number, laid out the way
    /// the model writes it: {\n  "w01": 3\n}
    private static func jsonRequest(_ passage: String, _ selectionMarked: Bool,
                                    _ words: [(word: String, senses: [Sense])]) -> (user: String, keys: [String], steps: [String]) {
        // Zero-padded so that sorted keys (in `stream`) keep the words in order: w01, w02, … w10.
        let keys = words.indices.map { String(format: "w%02d", $0 + 1) }
        return (chooseAllPrompt(passage, selectionMarked, words, labels: keys), keys,
                keys.enumerated().map { ($0 == 0 ? "{\n  \"" : ",\n  \"") + $1 + "\": " })
    }

    private static func chooseAllOnOneLine(passage: String, selectionMarked: Bool, words: [(word: String, senses: [Sense])],
                                           onPick: @MainActor (Int, Int) -> Void) async throws -> [Int?] {
        let (user, steps) = oneLineRequest(passage, selectionMarked, words)
        // A cap, so a reply that wanders off can't run on.
        let body = chooseAllBody(user, options: ["temperature": 0, "num_ctx": 2048, "num_predict": 8 * words.count + 8])
        // Each word, then its number, read in order from where the last one ended. A number
        // still being written (nothing after it yet) isn't taken until the reply is complete.
        // Returns, per word, nil until its number is read, then .some(nil) for a number
        // outside the list or .some(n) for a sense.
        func read(_ text: String, final: Bool) -> [Int??] {
            var out = [Int??](repeating: nil, count: words.count)
            var rest = Substring(text)
            for (i, w) in words.enumerated() {
                guard let r = rest.range(of: w.word) else { break }
                let after = rest[r.upperBound...].drop { $0 == "=" || $0 == " " || $0 == ":" }
                let digits = after.prefix { $0.isNumber }
                guard !digits.isEmpty, final || digits.endIndex < after.endIndex, let n = Int(digits) else { break }
                out[i] = .some((1...w.senses.count).contains(n) ? n : nil)
                rest = after[digits.endIndex...]
            }
            return out
        }
        if usesScoring {
            return try await pickByScoring(body, words: words, steps: steps, onPick: onPick)
        }
        var picked = [Bool](repeating: false, count: words.count)
        let text = try await stream(body) { text in
            for (i, n) in read(text, final: false).enumerated() where !picked[i] {
                if let n { picked[i] = true; if let n { onPick(i, n) } }
            }
        }
        let picks = read(text, final: true)
        guard picks.allSatisfy({ $0 != nil }) else { throw unexpected(text) }
        // The last number has nothing after it, so it's only certain now.
        for (i, n) in picks.enumerated() where !picked[i] { if let n = n! { await onPick(i, n) } }
        return picks.map { $0! }
    }

    private static func chooseAllAsJSON(passage: String, selectionMarked: Bool, words: [(word: String, senses: [Sense])],
                                        onPick: @MainActor (Int, Int) -> Void) async throws -> [Int?] {
        let (user, keys, steps) = jsonRequest(passage, selectionMarked, words)
        var props: [String: Any] = [:]
        for k in keys { props[k] = ["type": "integer"] }
        let body = chooseAllBody(user, options: ["temperature": 0, "num_ctx": 2048],
                                 format: ["type": "object", "properties": props, "required": keys])
        if usesScoring {
            return try await pickByScoring(body, words: words, steps: steps, onPick: onPick)
        }
        func valid(_ i: Int, _ n: Int?) -> Int? { n.flatMap { (1...words[i].senses.count).contains($0) ? $0 : nil } }
        var picks = [Int?](repeating: nil, count: words.count)
        let text = try await stream(body) { text in
            // A number is complete once something follows it.
            for m in text.matches(of: #/"w(\d+)"\s*:\s*(\d+)\s*[,}\s]/#) {
                guard let k = Int(m.1), words.indices.contains(k - 1), picks[k - 1] == nil,
                      let pick = valid(k - 1, Int(m.2)) else { continue }
                picks[k - 1] = pick
                onPick(k - 1, pick)
            }
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw unexpected(text) }
        return words.indices.map { i in picks[i] ?? valid(i, parsed[keys[i]] as? Int) }
    }

    /// With the built-in model, picks are read from the model's odds instead of a written
    /// reply (EmbeddedModel.pick): the same prompt and answer format, one model pass per word
    /// instead of one per token. LONGYAN_PICK=generate writes the reply, for comparison.
    static var usesScoring: Bool {
        backend == .embedded && ProcessInfo.processInfo.environment["LONGYAN_PICK"] != "generate"
    }

    private static func pickByScoring(_ body: [String: Any], words: [(word: String, senses: [Sense])], steps: [String],
                                      onPick: @MainActor (Int, Int) -> Void) async throws -> [Int?] {
        var picks: [Int?] = []
        let messages = body["messages"] as? [[String: String]] ?? []
        do {
            for try await p in limited(EmbeddedModel.shared.pick(messages: messages, steps: zip(steps, words).map { ($0, $1.senses.count) })) {
                try Task.checkCancellation()
                let i = picks.count
                record(words[i].word, p.number, p.confidence)
                picks.append(p.number)
                await onPick(i, p.number)
            }
        } catch { note(error); throw error }
        // A cancelled reader's loop ends as if the reply were over: that is a cancel, not a
        // short reply, and it says nothing about whether the model works.
        try Task.checkCancellation()
        note(nil)
        guard picks.count == words.count else { throw unexpected("\(picks.count) of \(words.count) picks") }
        return picks
    }

    /// How sure the model was of its latest pick for each word (0…1), for the evals' calibration
    /// lines. Only scoring picks have one.
    private static var confidences: [String: (number: Int, confidence: Double)] = [:]
    private static func record(_ word: String, _ n: Int, _ p: Double) { lock.withLock { confidences[word] = (n, p) } }
    package static func confidence(_ word: String, picked n: Int) -> Double? {
        lock.withLock { confidences[word].flatMap { $0.number == n ? $0.confidence : nil } }
    }

    static let translationInstructions = """
    You translate Chinese into natural, idiomatic English for a learner. Keep the meaning, tone and any slang or idiom \
    (translate its sense, not its characters). Reply with the English translation only.
    """

    /// EXPERIMENT (LONGYAN_PROMPT2=1): small words small models drop, and the subject they guess.
    static let promptV2 = ProcessInfo.processInfo.environment["LONGYAN_PROMPT2"] == "1"
    static let keepWords = "Keep the small words that change the meaning, such as 才 (only then), 都 (even, all), 又 (again), 却 (yet) and 也 (also). If the part has no subject, take it from the surrounding text; don't assume I or you."

    private static func contextPrompt(_ context: String, _ part: String) -> String {
        "Surrounding text: \(context)\nTranslate only this part of it: \(part)"
    }

    /// Fragments cut mid-clause, answered with just the fragment's English.
    private static let contextExamples = [
        ("他说话很客气，不过脾气很差，大家都怕他。", "不过脾气", "but his temper"),
        ("我们到了以后，经理让我们各自填一张表。", "经理让我们各自", "the manager had each of us"),
    ]

    /// A natural English translation, streamed: `partial` gets the text so far. Better than
    /// Apple's translator on slang and idioms (内卷 "involution", not "internal entanglement";
    /// 小意思 "a small token", not "a little interesting").
    /// `context` is the text the selection sits in; given it, only the selection is translated,
    /// but read the way the sentence means it (a clipped 别办入职 was "gender certificate").
    /// With `dict`, the built-in model can't use English words that only the sentence's other
    /// words mean (OutsideWords), and stops where its next word would be one once the
    /// selection is all said: 4B kept finishing the clause (卷了，我想 "…I want to lie flat").
    /// The card shows the translation as plain text, so markdown the model adds (it puts
    /// *…* round a 《》 title) would show as asterisks: they go, unless the Chinese had them
    /// too. A sentence that ends in 。 doesn't end its English on a comma.
    static func tidied(_ english: String, source: String, final: Bool) -> String {
        var t = english
        if !source.contains("*") {
            t = t.replacingOccurrences(of: #"\*\*(?=\S)([^*\n]+?)(?<=\S)\*\*"#, with: "$1", options: .regularExpression)
            t = t.replacingOccurrences(of: #"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#, with: "$1", options: .regularExpression)
        }
        if !source.contains("_") {
            t = t.replacingOccurrences(of: #"(?<![\w_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w_])"#, with: "$1", options: .regularExpression)
        }
        if final, source.range(of: #"[。！？!?.]["”’」』）)]*\s*$"#, options: .regularExpression) != nil {
            t = t.replacingOccurrences(of: #",(["”’]?)\s*$"#, with: ".$1", options: .regularExpression)
        }
        return t
    }

    /// A translation's request: the instructions, then the text; with `context`, two worked
    /// examples first and the text as a part of its surroundings.
    private static func translationMessages(_ text: String, context: String?, dict: CEDict?) -> [[String: String]] {
        var messages = [["role": "system", "content": translationInstructions + (promptV2 ? " " + keepWords : "")]]
        if let context {
            // Told only to translate the part, the 4B model still translated the whole sentence
            // about a third of the time; two worked examples stop that (real reading: 22/52 →
            // 44/52), and cost almost nothing, since Ollama reuses the cached prompt prefix.
            for (c, part, english) in contextExamples {
                messages.append(["role": "user", "content": contextPrompt(c, part)])
                messages.append(["role": "assistant", "content": english])
            }
            var prompt = contextPrompt(context, text)
            if let note = IdiomHints.note(for: text, dict: dict) { prompt += "\n" + note }   // EXPERIMENT
            messages.append(["role": "user", "content": prompt])
        } else {
            messages.append(["role": "user", "content": text])
        }
        return messages
    }

    package static func translate(_ text: String, context: String? = nil, dict: CEDict? = nil,
                          partial: @MainActor (String) -> Void = { _ in }) async throws -> String {
        let messages = translationMessages(text, context: context, dict: dict)
        let ended = StopFlag()
        var outsideWords: Set<String> = []
        var body: [String: Any] = [
            "model": name, "think": false,
            "options": ["temperature": 0, "num_ctx": 2048],
            "keep_alive": "5m",
            "messages": messages,
        ]
        if let context, let dict, ProcessInfo.processInfo.environment["LONGYAN_NO_BAN"] == nil {
            let (banned, outside) = OutsideWords.lists(part: text, context: context, dict: dict)
            outsideWords = outside
            if ProcessInfo.processInfo.environment["LONGYAN_BAN_LOG"] == "1" {
                FileHandle.standardError.write(Data("ban \(text): \(banned.joined(separator: " "))\n".utf8))
            }
            body["banned"] = banned
            let covers = OutsideWords.coverage(part: text, dict: dict), cut = ended
            body["endsAt"] = { @Sendable (s: String) -> Bool in
                guard covers(s) else { return false }
                cut.set()
                return true
            }
        }
        let banning = !(body["banned"] as? [String] ?? []).isEmpty
        let out = try await stream(body) { partial(tidied(banning ? clipped($0, cut: false) : $0.trimmingCharacters(in: .whitespacesAndNewlines), source: text, final: false)) }
        let t = tidied(banning ? clipped(out, cut: ended.isSet, outside: outsideWords) : out.trimmingCharacters(in: .whitespacesAndNewlines), source: text, final: true)
        // Kept from a word it wanted, the model now and then just stops: 这是他承认与被怀疑是
        // 中国间谍的女子有婚外情后 came back as "this was his", its "first" being the next
        // clause's 首次 (or it says nothing at all). A reply that short for its selection
        // (fewer than one English word to four characters, of eight or more) is no
        // translation: the selection is translated again on its own. Measured on 141 replies
        // written around kept-out words: whole ones have 0.5 to 0.8 words a character, and the
        // shortest right one of eight characters or more had 3 words for 10 (so not a third:
        // that one, done again without its sentence, came out wrong). Only where words are
        // kept out: the built-in model.
        if banning, backend == .embedded, stoppedShort(t, for: text) { return try await translate(text, partial: partial) }
        guard !t.isEmpty else { throw NSError(domain: "LongyanReader", code: 6, userInfo: [NSLocalizedDescriptionKey: "empty translation"]) }
        // With context it now and then answers in Chinese (胜任或轻视这份工作); alone it doesn't.
        if context != nil, t.contains(where: isCJK) { return try await translate(text, partial: partial) }
        return t
    }

    /// Whether `english` is too short to be a translation of `text`: under one word to four
    /// Chinese characters, for a selection of eight or more.
    static func stoppedShort(_ english: String, for text: String) -> Bool {
        let characters = text.filter(isCJK).count
        return characters >= 8 && english.split(whereSeparator: \.isWhitespace).count * 4 < characters
    }

    /// A reply written around kept-out words, tidied: its first line only (blocked from its
    /// next word, the model now and then starts over on a new line), and no word left hanging
    /// at the end: an article; a joining word when it stopped at a kept-out word (东西又便宜
    /// "the items are both cheap and", the "delicious" being 好吃's); a word only the outside
    /// words' glosses have, then the "to" before it (催我早点 "urged me to get", the "married"
    /// being 结婚's).
    static func clipped(_ reply: String, cut: Bool, outside: Set<String> = []) -> String {
        var t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nl = t.firstIndex(where: \.isNewline) { t = String(t[..<nl]) }
        var dangling: Set<String> = cut ? ["a", "an", "the", "and", "but", "or"] : ["a", "an", "the"]
        var words = t.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        while words.count > 1, let last = words.last?.lowercased() {
            if outside.contains(OutsideWords.stem(last)) { dangling.insert("to") }
            else if !dangling.contains(last) { break }
            words.removeLast()
        }
        return words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Runs a chat request with streaming on; `onText` gets the reply so far after each piece.
    private static func stream(_ body: [String: Any], onText: @MainActor (String) -> Void) async throws -> String {
        if backend == .embedded {
            let options = body["options"] as? [String: Any] ?? [:]
            let keys = (body["format"] as? [String: Any])?["required"] as? [String]
            var text = ""
            do {
                for try await t in limited(EmbeddedModel.shared.stream(messages: body["messages"] as? [[String: String]] ?? [],
                                                                       maxTokens: options["num_predict"] as? Int,
                                                                       grammar: keys.map(EmbeddedModel.jsonGrammar),
                                                                       banned: body["banned"] as? [String] ?? [],
                                                                       endsAt: body["endsAt"] as? @Sendable (String) -> Bool)) {
                    try Task.checkCancellation()
                    if t != text { text = t; await onText(text) }
                }
            } catch { note(error); throw error }
            try Task.checkCancellation()   // (as in `pickByScoring`)
            note(nil)
            return text
        }
        #if canImport(Darwin)
        var body = body
        body["stream"] = true
        body["banned"] = nil; body["endsAt"] = nil   // built-in model only
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        // Sorted keys keep schema properties in order, so the model answers them in order.
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        req.timeoutInterval = 60
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "LongyanReader", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "local model: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"])
        }
        var text = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let piece = (obj["message"] as? [String: Any])?["content"] as? String, !piece.isEmpty {
                text += piece
                await onText(text)
            }
            if obj["done"] as? Bool == true {
                // LONGYAN_TIMING=1: where a request's time went (prompt reading vs. answering).
                if ProcessInfo.processInfo.environment["LONGYAN_TIMING"] == "1" {
                    let ms = { (k: String) in ((obj[k] as? Double) ?? 0) / 1_000_000 }
                    FileHandle.standardError.write(Data(String(format: "timing: prompt %d tok %.0f ms, answer %d tok %.0f ms, total %.0f ms\n",
                        obj["prompt_eval_count"] as? Int ?? 0, ms("prompt_eval_duration"),
                        obj["eval_count"] as? Int ?? 0, ms("eval_duration"), ms("total_duration")).utf8))
                }
                break
            }
        }
        return text
        #else
        // Streaming a reply needs URLSession's byte stream, which only Apple's Foundation has.
        throw NSError(domain: "LongyanReader", code: 5, userInfo: [NSLocalizedDescriptionKey: "Ollama isn't supported on this platform"])
        #endif
    }

    /// One word's sense, asked the way a phrase card asks: on casual uses this picked better
    /// than a dedicated prompt with the model's own wording first (27/30 against 22/30). The
    /// passage marks the word and keeps the text around it, which can decide the sense.
    static func choose(_ context: WordInContext, senses: [Sense]) async throws -> SenseChoice {
        // The JSON form here: for one word the one-line reply saves only ~0.1 s, and the card
        // is prepared while the reader moves to click, while JSON scored a little better
        // (real reading 36/39 against 34/39).
        guard let n = try await chooseAllAsJSON(passage: context.markedPassage, selectionMarked: false,
                                                words: [(context.word, senses)], onPick: { _, _ in }).first ?? nil
        else { throw NoSenseFits() }
        return SenseChoice(senseNumber: n, meaningHere: headlineGloss(senses[n - 1]))
    }
}

// MARK: What longyan-core-check prints about a pick's input

/// The gate for changes that must not alter what the model reads. core-check prints three lines
/// from these, and scripts/core-check-expected.txt holds them:
///
/// `prompt lines`: `promptLines` for every headword of cedict_ts.u8 and extra-words.u8, under
///   its simplified and its traditional form. Its hash moves when any sense line a pick could
///   be sent moves: a definition, which definitions count as meanings, their order and which
///   are rare (the dictionary's rules, sense-order.tsv), the 14-sense cap, how pinyin is
///   written, a noted sense's hint (the first sentence of its note in notes.json), a sense's
///   first example (examples.json), the traditional-to-simplified lookup those two go through,
///   or the line's own layout.
/// `fixed prompt text`: `fixedPromptText`. Its hash moves when the instructions, the lines
///   round the passage and the senses, the answer's layout, the translation's worked examples
///   or the chat template move.
/// `pick data`: `pickData`, the hand-written files a pick depends on, each hashed whole.
///
/// What none of them covers: the text taken from the page (the passage and how much of it is
/// sent, the 【】 marks, the selection's own words in a translation request); which words are
/// asked about and how they are grouped into requests; cues and rules that settle a sense with
/// no request; switches read from the environment (LONGYAN_PROMPT2, LONGYAN_HINTS and the
/// like); the words a translation is kept from using; the context size, the tokenizer and the
/// model file. Those need the same lookups run before and after (`--bench`).
package extension LocalModel {
    /// The sense lines a pick's prompt holds for `word`, in whatever sentence it is asked.
    static func promptLines(for word: String, dict: CEDict) -> [String] {
        dict.senses(for: word).forModel.enumerated().map { senseLine(word, number: $0 + 1, $1) }
    }

    /// Every kind of request the built-in model is sent, written out for made-up input (the
    /// words A, B and C, which no data file has): what is left is the text the code supplies.
    static func fixedPromptText() -> String {
        func sense(_ g: String) -> Sense { Sense(pinyin: "a1", gloss: g) }
        let words: [(word: String, senses: [Sense])] = [("A", [sense("one"), sense("two")]), ("B", [sense("three")]), ("C", [sense("four")])]
        func shown(_ user: String, _ steps: [String]) -> String {
            EmbeddedModel.render([["role": "system", "content": chooseAllInstructions], ["role": "user", "content": user]])
                + steps.joined(separator: "#")
        }
        let line = oneLineRequest("PASSAGE", false, words), marked = oneLineRequest("PASSAGE", true, Array(words.prefix(1)))
        let json = jsonRequest("PASSAGE", false, Array(words.prefix(2)))
        return [shown(line.user, line.steps), shown(marked.user, marked.steps), shown(json.user, json.steps),
                EmbeddedModel.render(translationMessages("PART", context: nil, dict: nil)),
                EmbeddedModel.render(translationMessages("PART", context: "CONTEXT", dict: nil))].joined(separator: "\n---\n")
    }

    /// The hand-written data a pick depends on besides the dictionary, each as text in a fixed
    /// order: the hints (what `noteHint` adds for each note), the cues that settle a sense
    /// with no request, the examples, and sense-order.tsv's lines.
    static func pickData() -> [(name: String, count: Int, text: String)] {
        func lines(_ l: [String]) -> String { l.map { $0 + "\n" }.joined() }
        let hints = NotesStore.shared.keys.sorted().map { "\($0)\t\(hint(of: NotesStore.shared[$0]!.note))" }
        let cues = NoteCues.byWord.keys.sorted().flatMap { w in NoteCues.byWord[w]!.map { "\(w)\t\($0.cue)\t\($0.gloss)" } }
        let examples = ExamplesStore.shared.keys.sorted().map { "\($0)\t" + ExamplesStore.shared[$0]!.joined(separator: "\t") }
        let order = SenseOrder.shared.keys.sorted().map { w -> String in
            let o = SenseOrder.shared[w]!
            return "\(w)\t\(o.count)\t" + o.common.map(String.init).joined(separator: " ") + "|" + o.rare.map(String.init).joined(separator: " ")
        }
        return [("hints", hints.count, lines(hints)), ("cues", cues.count, lines(cues)),
                ("examples", examples.count, lines(examples)), ("order lines", order.count, lines(order))]
    }

    /// What `CEDict.senses` takes one raw definition for today.
    static func definitionKind(_ definition: String) -> String {
        CEDict.isDatingLabel(definition) ? "dating label" : CEDict.isCrossReference(definition) ? "cross-reference" : "meaning"
    }
}

/// The model answered, but with no sense from the list: the word is left in dictionary order
/// rather than matched some other way.
package struct NoSenseFits: LocalizedError {
    package var errorDescription: String? { "none of the dictionary's meanings was picked" }
}

#if os(Windows)
extension LocalModel {
    /// The GPU self-test's pick (Windows): a word card's request for a fixed sentence, built the
    /// way chooseAllOnOneLine builds it, so the test reads a prompt like a card's.
    package static func gpuTestPick() -> (messages: [[String: String]], steps: [(text: String, count: Int)]) {
        let words: [(word: String, senses: [Sense])] = [
            ("得", [Sense(pinyin: "de2", gloss: "to obtain; to get; to catch (an illness)"),
                    Sense(pinyin: "de5", gloss: "structural particle: used after a verb to show effect or degree"),
                    Sense(pinyin: "dei3", gloss: "to have to; must")]),
            ("感冒", [Sense(pinyin: "gan3 mao4", gloss: "to catch cold; a cold"),
                      Sense(pinyin: "gan3 mao4", gloss: "(coll.) to be interested in")]),
            ("吃", [Sense(pinyin: "chi1", gloss: "to eat"),
                    Sense(pinyin: "chi1", gloss: "to suffer; to be subjected to"),
                    Sense(pinyin: "chi1", gloss: "to absorb; to soak up")]),
        ]
        let labels = words.indices.map { "w\($0 + 1)" }
        let user = chooseAllPrompt("他得了感冒，吃不了饭。", false, words, labels: labels)
            + "\n\nReply on one line with each word and its sense number, in order, like: "
            + words.prefix(2).enumerated().map { "\($1.word)=\($0 + 1)" }.joined(separator: " ")
        let messages = [["role": "system", "content": chooseAllInstructions], ["role": "user", "content": user]]
        let steps = words.enumerated().map { (($0 == 0 ? "" : " ") + $1.word + "=", $1.senses.count) }
        return (messages, steps)
    }
}
#endif
