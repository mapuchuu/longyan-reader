import Foundation
import LongyanCore

/// Build-time nuance notes, written by Claude through the Message Batches API.
///
///   --notes-select <jieba dict.txt> <out.json> [count]   choose the pilot words
///   --notes-submit <selection.json> <batch.json>         submit the batch
///   --notes-status <batch.json>                          processing status
///   --notes-fetch  <batch.json> <notes.json> <review.md> download, validate, write review
///
/// The API key is read from the macOS keychain (service "longyan-anthropic") or
/// ANTHROPIC_API_KEY, and never printed.
enum NotesBuilder {
    static let model = "claude-opus-5-5"

    // MARK: Selection

    struct PilotWord: Codable {
        let word: String
        let rank: Int
        let kind: String            // "frequent" or "idiom"
        let senses: [PilotSense]
    }
    struct PilotSense: Codable {
        let index: Int
        let pinyin: String          // numbered, as in CC-CEDICT
        let gloss: String
    }

    /// Frequent words sampled evenly across the top 30,000 (so the pilot sees common
    /// and mid-frequency words), plus the most frequent idioms. Proper nouns, particles,
    /// single-sense cross-references and non-dictionary words are skipped.
    static func select(frequencyFile: URL, dict: CEDict, count: Int) throws -> [PilotWord] {
        var ranked: [String] = []
        for line in try String(contentsOf: frequencyFile, encoding: .utf8).split(separator: "\n") {
            let word = String(line.split(separator: " ").first ?? "")
            guard !word.isEmpty, word.allSatisfy(isCJK), dict.contains(word) else { continue }
            ranked.append(word)
        }
        // jieba's file is not sorted by frequency; sort by its count column.
        var freq: [String: Int] = [:]
        for line in try String(contentsOf: frequencyFile, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count >= 2, let n = Int(parts[1]) { freq[String(parts[0])] = n }
        }
        ranked = Array(Set(ranked)).sorted { (freq[$0] ?? 0) > (freq[$1] ?? 0) }

        func pilot(_ word: String, rank: Int, kind: String) -> PilotWord? {
            let senses = dict.senses(for: word).forModel
            guard !senses.isEmpty, !particleWords.contains(word),
                  !(dict.entries(for: word).allSatisfy(\.isProperNoun)) else { return nil }
            return PilotWord(word: word, rank: rank, kind: kind,
                             senses: senses.enumerated().map { PilotSense(index: $0.offset + 1, pinyin: $0.element.pinyin, gloss: $0.element.gloss) })
        }

        let idiomTarget = count / 5
        var idioms: [PilotWord] = []
        for (i, w) in ranked.enumerated() where w.count == 4 && idioms.count < idiomTarget {
            if dict.entries(for: w).contains(where: { $0.definitions.contains { $0.contains("(idiom)") } }),
               let p = pilot(w, rank: i + 1, kind: "idiom") { idioms.append(p) }
        }

        let frequentTarget = count - idioms.count
        let pool = Array(ranked.prefix(30_000).enumerated())
        let step = max(1, pool.count / (frequentTarget * 2))
        var frequent: [PilotWord] = []
        var seen = Set(idioms.map(\.word))
        for (i, w) in pool where i % step == 0 && frequent.count < frequentTarget && !seen.contains(w) {
            if let p = pilot(w, rank: i + 1, kind: "frequent") { frequent.append(p); seen.insert(w) }
        }
        return frequent + idioms
    }

    /// Pilot words from a hand-written list: lines are words; a line "# idioms" switches
    /// the kind for the lines after it. Words the dictionary doesn't have are reported.
    static func fromList(_ text: String, dict: CEDict) -> (words: [PilotWord], missing: [String]) {
        var words: [PilotWord] = []
        var missing: [String] = []
        var kind = "frequent"
        var seen: Set<String> = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { if line.contains("idiom") { kind = "idiom" }; continue }
            for w in line.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init) where !w.isEmpty && !seen.contains(w) {
                seen.insert(w)
                let senses = dict.senses(for: w).forModel
                guard !senses.isEmpty, !dict.entries(for: w).allSatisfy(\.isProperNoun) else { missing.append(w); continue }
                words.append(PilotWord(word: w, rank: 0, kind: kind,
                                       senses: senses.enumerated().map { PilotSense(index: $0.offset + 1, pinyin: $0.element.pinyin, gloss: $0.element.gloss) }))
            }
        }
        return (words, missing)
    }

    // MARK: Batches from the lookup log

    /// Every word judged so far, in the pilot or a batch, with or without a note.
    static func judgedWords(root: URL = URL(fileURLWithPath: "notes")) throws -> [PilotWord] {
        let batches = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("batches").path)) ?? []
        let dirs = ["pilot"] + batches.sorted().map { "batches/\($0)" }
        return try dirs.flatMap { dir -> [PilotWord] in
            let url = root.appendingPathComponent(dir).appendingPathComponent("selection.json")
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            return try JSONDecoder().decode([PilotWord].self, from: Data(contentsOf: url))
        }
    }

    /// Words the reader looked up that haven't been judged, most looked-up first, with a
    /// sentence each came from. Single characters are left out, as are the simulation's lookups.
    static func unjudgedLookups() throws -> [(word: String, count: Int, sentence: String)] {
        let judged = Set(try judgedWords().map(\.word))
        var counts: [String: Int] = [:], sentences: [String: String] = [:]
        // The history's place before 1.0, until the app has run once and moved it.
        let log = Log.text() ?? (try? String(contentsOf: Log.directory.appendingPathComponent("lookups.jsonl"), encoding: .utf8)) ?? ""
        for line in log.split(separator: "\n") {   // not isNewline: JSON leaves U+2028 unescaped
            guard let r = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  !["Simulation", "Demo"].contains(r["app"] as? String ?? "") else { continue }
            let words = (r["words"] as? [String]) ?? (r["word"] as? String).map { [$0] } ?? []
            let sentence = (r["sentence"] as? String) ?? (r["text"] as? String) ?? ""
            for w in words where w.count > 1 && !judged.contains(w) {
                counts[w, default: 0] += 1
                if sentence.count > (sentences[w]?.count ?? 0), sentence.count < 80 { sentences[w] = sentence }
            }
        }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .map { ($0.key, $0.value, sentences[$0.key] ?? "") }
    }

    /// What the next batch draws on: the reader's unjudged lookups, then notes/frequency.txt in order.
    static func nextCandidates() throws -> [(word: String, count: Int, sentence: String)] {
        let lookups = try unjudgedLookups()
        let taken = Set(try judgedWords().map(\.word)).union(lookups.map(\.word))
        let ranked = try String(contentsOfFile: "notes/frequency.txt", encoding: .utf8)
            .split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
        return lookups + ranked.filter { !taken.contains($0) }.map { ($0, 0, "") }
    }

    // MARK: Prompt

    /// Adapted from the Longyan Chrome extension's note prompt, judged per dictionary sense.
    static let systemPrompt = """
    You write nuance notes for a Chinese reading tool used by English speakers. For a Chinese word, you get its numbered CC-CEDICT senses. For each sense, decide whether the English gloss loses something a reader needs.

    Set tag to "lost_in_translation" if the English cannot carry the full meaning or register of the Chinese in that sense (e.g. 掠夺 as "plunder" loses the implied organized violence; 有识之士 implies moral obligation, not just intelligence: if you see clearly, you are duty-bound to speak).
    Set tag to "cultural_context" if understanding that sense requires knowledge specific to Chinese history, politics, society or culture (e.g. 农民起义 is a Marxist historiographic category, not a neutral descriptor).
    Set tag to "none" for everything else. Do not over-tag: most senses of most words are "none", including most common words. A sense is not tagged just because it is Chinese, polite, formal, or has a near synonym.

    When tag is not "none", write a short, plain usage note, like a good learner's dictionary (notes/style.md). The card already shows the meaning, so don't restate it: lead with what it can't say. Say who uses the word and when (in offices, online, in official language, sarcastically, as an insult), and give a short Chinese phrase with its English when that shows the point best. One or two sentences, under about 160 characters when possible.

    Don't start a sentence with "You" or put the reader in an imagined scene ("You picture", "You hear", "you feel"). Don't describe feelings the reader is assumed to share, end on a neat aphorism, or use soft filler (warm, stings, quietly, faint, a wink). Examples of the voice:
    研究: In an office, 我们研究研究 ("we'll look into it") often means no, or not soon.
    小人: Someone who schemes against others behind their back. A strong insult; 防小人 means watching out for backstabbers.
    好意思: Mostly heard in accusations: 你还好意思说？ "How can you say that with a straight face?"
    饺子: The traditional New Year's Eve food in northern China, usually made together by the whole family.

    Never use em dashes. Never use the words "historiographic", "invokes" or "refers to". No meta-commentary about translation, language, English, or cultural gaps.

    When tag is "none", note is an empty string. Return one entry per sense, using the sense numbers given.
    """

    static func userPrompt(_ w: PilotWord) -> String {
        let senses = w.senses.map { "\($0.index). [\(Pinyin.marked($0.pinyin))] \($0.gloss)" }.joined(separator: "\n")
        return "Word: \(w.word)\nSenses:\n\(senses)"
    }

    static let outputSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "senses": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "index": ["type": "integer"],
                        "tag": ["type": "string", "enum": ["none", "lost_in_translation", "cultural_context"]],
                        "note": ["type": "string"],
                    ],
                    "required": ["index", "tag", "note"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["senses"],
        "additionalProperties": false,
    ]

    // MARK: Batch API (raw HTTP: there is no official Swift SDK)

    static func apiKey() throws -> String {
        if let k = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !k.isEmpty { return k }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "longyan-anthropic", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        p.waitUntilExit()
        let key = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard p.terminationStatus == 0, !key.isEmpty else {
            throw NSError(domain: "LongyanReader", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "No API key: add one with  security add-generic-password -s longyan-anthropic -a api -w"])
        }
        return key
    }

    static func request(_ method: String, _ url: URL, body: Data? = nil) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(try apiKey(), forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = body
        req.timeoutInterval = 120
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "LongyanReader", code: status, userInfo: [NSLocalizedDescriptionKey:
                "HTTP \(status): \(String(data: data, encoding: .utf8)?.prefix(400) ?? "")"])
        }
        return data
    }

    static func submit(_ words: [PilotWord]) async throws -> [String: Any] {
        let system: [[String: Any]] = [["type": "text", "text": systemPrompt, "cache_control": ["type": "ephemeral"]]]
        let requests: [[String: Any]] = words.enumerated().map { i, w in
            [
                "custom_id": "w\(i)",
                "params": [
                    "model": model,
                    "max_tokens": 8000,
                    "system": system,
                    "output_config": ["effort": "medium", "format": ["type": "json_schema", "schema": outputSchema]],
                    "messages": [["role": "user", "content": userPrompt(w)]],
                ] as [String: Any],
            ]
        }
        let body = try JSONSerialization.data(withJSONObject: ["requests": requests])
        let data = try await request("POST", URL(string: "https://api.anthropic.com/v1/messages/batches")!, body: body)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    static func status(id: String) async throws -> [String: Any] {
        let data = try await request("GET", URL(string: "https://api.anthropic.com/v1/messages/batches/\(id)")!)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    // MARK: Results

    struct Note: Codable {
        let word: String
        let pinyin: String
        let gloss: String
        let tag: String
        let note: String
        var problems: [String]
    }

    struct FetchReport {
        var notes: [Note] = []
        var errored: [String] = []
        var inputTokens = 0, outputTokens = 0, cacheReadTokens = 0, cacheWriteTokens = 0
        var sensesTotal = 0
    }

    /// Downloads results (JSONL, any order: keyed by custom_id) and checks each note.
    static func fetch(id: String, words: [PilotWord]) async throws -> FetchReport {
        let batch = try await status(id: id)
        guard batch["processing_status"] as? String == "ended", let urlString = batch["results_url"] as? String,
              let url = URL(string: urlString) else {
            throw NSError(domain: "LongyanReader", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "Batch not finished yet: \(batch["processing_status"] ?? "?")"])
        }
        let data = try await request("GET", url)
        var report = FetchReport()
        let byID = Dictionary(uniqueKeysWithValues: words.enumerated().map { ("w\($0.offset)", $0.element) })
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let cid = row["custom_id"] as? String, let w = byID[cid],
                  let result = row["result"] as? [String: Any] else { continue }
            guard result["type"] as? String == "succeeded", let message = result["message"] as? [String: Any] else {
                report.errored.append("\(w.word): \(result["type"] ?? "?")")
                continue
            }
            if let usage = message["usage"] as? [String: Any] {
                report.inputTokens += usage["input_tokens"] as? Int ?? 0
                report.outputTokens += usage["output_tokens"] as? Int ?? 0
                report.cacheReadTokens += usage["cache_read_input_tokens"] as? Int ?? 0
                report.cacheWriteTokens += usage["cache_creation_input_tokens"] as? Int ?? 0
            }
            guard message["stop_reason"] as? String == "end_turn" else {
                report.errored.append("\(w.word): stop_reason \(message["stop_reason"] ?? "?")")
                continue
            }
            let text = (message["content"] as? [[String: Any]] ?? []).first { $0["type"] as? String == "text" }?["text"] as? String ?? ""
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let senses = parsed["senses"] as? [[String: Any]] else {
                report.errored.append("\(w.word): unparseable output")
                continue
            }
            report.sensesTotal += w.senses.count
            for s in senses {
                guard let i = s["index"] as? Int, let sense = w.senses.first(where: { $0.index == i }),
                      let tag = s["tag"] as? String, tag != "none" else { continue }
                let note = (s["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                report.notes.append(Note(word: w.word, pinyin: sense.pinyin, gloss: sense.gloss, tag: tag, note: note,
                                         problems: problems(in: note)))
            }
        }
        return report
    }

    /// Notes written by hand (or in a session) as TSV: word, sense number, L/C, note.
    static func fromTSV(_ text: String, words: [PilotWord]) -> FetchReport {
        var report = FetchReport()
        report.sensesTotal = words.map(\.senses.count).reduce(0, +)
        let byWord = Dictionary(words.map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t", maxSplits: 3).map(String.init)
            guard cols.count == 4, let w = byWord[cols[0]], let i = Int(cols[1]),
                  let sense = w.senses.first(where: { $0.index == i }) else {
                report.errored.append("unmatched line: \(line.prefix(40))")
                continue
            }
            let tag = cols[2] == "C" ? "cultural_context" : "lost_in_translation"
            report.notes.append(Note(word: w.word, pinyin: sense.pinyin, gloss: sense.gloss, tag: tag, note: cols[3],
                                     problems: problems(in: cols[3])))
        }
        return report
    }

    /// Copies each note onto the senses that are paraphrases of it (note-covers.tsv:
    /// word, noted sense, covered senses), so it shows whichever paraphrase is picked.
    static func applyCovers(_ text: String, to report: inout FetchReport, words: [PilotWord]) {
        let byWord = Dictionary(words.map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t").map(String.init)
            guard cols.count == 3, let w = byWord[cols[0]], let i = Int(cols[1]),
                  let noted = w.senses.first(where: { $0.index == i }),
                  let note = report.notes.first(where: { $0.word == w.word && $0.gloss == noted.gloss }) else {
                report.errored.append("unmatched cover: \(line.prefix(30))")
                continue
            }
            for j in cols[2].split(separator: ",").compactMap({ Int($0) }) {
                guard let sense = w.senses.first(where: { $0.index == j }),
                      !report.notes.contains(where: { $0.word == w.word && $0.gloss == sense.gloss }) else { continue }
                report.notes.append(Note(word: w.word, pinyin: sense.pinyin, gloss: sense.gloss, tag: note.tag,
                                         note: note.note, problems: note.problems))
            }
        }
    }

    /// Mechanical checks on a note; anything flagged is held back from the app.
    static func problems(in note: String) -> [String] {
        var out: [String] = []
        if note.isEmpty { out.append("empty") }
        if note.contains("—") || note.contains("–") { out.append("em dash") }
        // A sentence ends at . ! ? followed by a space and a capital, or the end ("9 a.m." isn't one).
        let enders = (try? NSRegularExpression(pattern: "[.!?](\\s+[A-Z\"“]|\\s*$)"))?
            .numberOfMatches(in: note, range: NSRange(note.startIndex..., in: note)) ?? 0
        if enders > 2 { out.append("\(enders) sentences") }
        if note.count > 320 { out.append("\(note.count) characters") }
        let lower = note.lowercased()
        for banned in ["historiographic", "invokes", "refers to", "translat", "in english", "english word"] where lower.contains(banned) {
            out.append("uses \"\(banned)\"")
        }
        out += styleProblems(in: note)
        return out
    }

    /// A usage note (usage-notes.json): short, at least one Chinese example of two or more
    /// characters (with its English in quotes or not: 把书放下 is "put the book down"; 一张纸, 两张票), no em dash, no sentence starting with "You", none of the grammar
    /// terms a reader may not know, and no talk of learners or mistakes outside a quoted translation.
    static func usageProblems(in note: String) -> [String] {
        var out: [String] = []
        if note.count > 280 { out.append("\(note.count) characters (280 at most)") }
        if note.range(of: #"\p{Han}{2,}"#, options: .regularExpression) == nil {
            out.append("no Chinese example of two or more characters")
        }
        if note.contains("—") || note.contains("–") { out.append("em dash") }
        // Our own sentences only: an English rendering in straight double quotes ("You're a student,
        // right?") is a translation, so its words go, keeping a full stop at its end ("go." You …).
        let ours = note.replacingOccurrences(of: #""[^"]*?([.!?]?)""#, with: "\"$1\"", options: .regularExpression)
        if ours.range(of: #"(^|[.!?？！。]["”’]?\s*|”\s*)You\b"#, options: .regularExpression) != nil {
            out.append("a sentence starts with You")
        }
        // Whole words (and their plurals): "complementary" is not "complement".
        for term in ["aspect", "complement", "particle", "measure word", "classifier", "modal", "adverb", "preposition", "passive"]
            where note.range(of: "\\b" + term + "(s|es)?\\b", options: [.regularExpression, .caseInsensitive]) != nil {
            out.append("uses \"\(term)\"")
        }
        // Whole words, in our own sentences only (not inside a quoted translation).
        for term in ["learners?", "beginners?", "mistakes?", "easy to get wrong"]
            where ours.range(of: "\\b" + term + "\\b", options: [.regularExpression, .caseInsensitive]) != nil {
            out.append("uses \"\(term.replacingOccurrences(of: "s?", with: ""))\"")
        }
        return out
    }

    /// Everything wrong with usage-notes.json, one line each: the lint above, a reading or an
    /// `only` part the dictionary doesn't have, and the cases the cards rely on.
    @MainActor static func usageCheck(dict: CEDict) -> [String] {
        var out: [String] = []
        let notes = UsageNotes.shared.sorted { $0.word < $1.word }
        if notes.isEmpty { out.append("usage-notes.json didn't load") }
        for n in notes {
            for p in usageProblems(in: n.note) { out.append("usage note \(n.word): \(p)") }
            let reading = dict.senses(for: n.word, handOrdered: false).filter { $0.pinyin == n.pinyin }
            if reading.isEmpty { out.append("usage note \(n.word): no sense read \(n.pinyin)") }
            for part in n.only ?? [] where !reading.contains(where: { $0.gloss.localizedCaseInsensitiveContains(part) }) {
                out.append("usage note \(n.word): no \(n.pinyin) sense has \"\(part)\"")
            }
        }
        // Two notes for one word (只 zhī / zhǐ) never both fit a sense: the card would show the first only.
        // A note shown only after a time (就) and one shown elsewhere may: their places never meet.
        for (word, entries) in Dictionary(grouping: notes, by: \.word) where entries.count > 1 {
            for s in dict.senses(for: word, handOrdered: false)
                where entries.filter({ $0.fits(s) && $0.after == "time" }).count > 1 || entries.filter({ $0.fits(s) && $0.after != "time" }).count > 1 {
                out.append("usage note \(word): two notes fit [\(s.pinyin)] \(s.gloss)")
            }
        }
        // The cases: the card's note for a word in a sentence with the sense picked (nil: still picking).
        func card(_ text: String, _ word: String, _ gloss: String?) -> StoredNote? {
            let chars = Array(text)
            guard let start = text.range(of: word).map({ text.distance(from: text.startIndex, to: $0.lowerBound) }) else { return nil }
            let senses = dict.senses(for: word)
            let state = LookupState(context: Segmenter.context(for: start..<(start + word.count), in: chars), senses: senses, phase: .choosing)
            if let gloss, let i = senses.firstIndex(where: { $0.gloss.contains(gloss) }) {
                state.receive(SenseChoice(senseNumber: i + 1, meaningHere: gloss))
            }
            return state.shownNote
        }
        func usage(_ n: StoredNote?) -> Bool { n?.tag == StoredNote.usageTag }
        // A phrase row: no note on the dictionary-order guess, nor while the row is asked again; one on a pick.
        func phraseRow() -> Bool {
            let row = PhraseState(selection: Selection(passage: Array("他六点就来了"), range: 0..<6, bounds: nil, source: .focused, appName: nil), dict: dict)
            guard let jiu = row.tokens.first(where: { $0.text == "就" }), let list = row.senses[jiu.id],
                  let i = list.firstIndex(where: { $0.gloss.contains("as soon as") }) else { return false }
            let guess = row.note(jiu) == nil
            row.failures[jiu.id] = "no pick"
            let failed = row.note(jiu) == nil
            row.choosing.insert(jiu.id)
            let asking = row.note(jiu) == nil
            row.choosing.remove(jiu.id)
            row.choices[jiu.id] = SenseChoice(senseNumber: i + 1, meaningHere: "as soon as")
            return guess && failed && asking && usage(row.note(jiu))
        }
        func starts(_ n: StoredNote?, _ prefix: String) -> Bool { usage(n) && n?.note.hasPrefix(prefix) == true }
        let late = "Put after a time", then = "The second action"
        // 就: the note for "after a time or amount" where UsageNotes.followsTime holds; no note where only
        // nearTime does (a number or time close by: not sure); the other note elsewhere.
        let jiu: [(String, String, String?)] = [
            ("他六点就来了", "as soon as", late),
            ("他6点就来了", "as soon as", late),
            ("他六点钟就到了", "as soon as", late),
            ("十块钱就够了", "as soon as", late),
            ("十多分钟就到", "as soon as", late),
            ("两个小时就做完了", "as soon as", late),
            ("一个半小时就到了", "as soon as", late),
            ("三天就看完了", "as soon as", late),
            ("他今天就走", "as soon as", late),
            ("现在就去", "as soon as", late),
            ("两点半就到了", "as soon as", late),
            ("十点多就睡了", "as soon as", late),
            ("三点一刻就开始", "as soon as", late),
            ("八点整就出发", "as soon as", late),
            ("五块多就买到了", "as soon as", late),
            ("三个多月就学会了", "as soon as", late),
            ("两个多小时就到了", "as soon as", late),
            ("一个多星期就好了", "as soon as", late),
            ("今晚就走", "as soon as", late),
            ("去年就毕业了", "as soon as", late),
            ("星期一就开学", "as soon as", late),
            ("今晚八点就走", "as soon as", late),
            ("他前天就走了", "as soon as", late),
            ("周末就回来", "as soon as", late),
            ("礼拜天就到", "as soon as", late),
            ("2020年就毕业了", "as soon as", late),
            ("三岁就会读书", "as soon as", late),
            ("五分钟就好", "as soon as", late),
            ("明年就毕业", "as soon as", late),
            ("他早上就走了", "as soon as", late),
            ("十二点就睡了", "as soon as", late),
            ("半个月就学会了", "as soon as", late),
            ("一年就回来", "as soon as", late),
            ("第二天就走了", "as soon as", late),
            ("刚才就说了", "as soon as", late),
            ("一会儿就好", "as soon as", late),
            ("他每天六点就起床", "as soon as", late),
            ("他一个星期就看完了", "as soon as", late),
            ("吃完就走", "as soon as", then),
            ("一看就懂", "as soon as", then),
            ("一听就明白", "as soon as", then),
            ("他一进门就笑了", "as soon as", then),
            ("说完就走了", "as soon as", then),
            ("你来我就走", "as soon as", then),
            ("他很快就来", "as soon as", then),
            ("一到家就睡觉", "as soon as", then),
            ("他马上就来", "as soon as", then),
            ("这个就是", "as soon as", then),
            ("那天就下雨了", "as soon as", then),
            ("如果下雨就不去", "in that case", then),
            ("要是你不去我就不去", "in that case", then),
            ("差一点就迟到了", "as soon as", nil),
            ("一到五点就下班", "as soon as", nil),
            ("每天一到晚上就困", "as soon as", nil),
            ("早一点就好了", "as soon as", nil),
            ("快一点就好了", "as soon as", nil),
            ("一点就通", "as soon as", nil),
            ("一下就好了", "as soon as", nil),
            ("两百就够了", "as soon as", nil),
            ("看一眼就走", "as soon as", nil),
            ("三个人就够了", "as soon as", nil),
            ("他一个人就做完了", "as soon as", nil),
            ("买了三本书就走了", "as soon as", nil),
            ("一半就够了", "as soon as", nil),
            ("三年前就来过", "as soon as", nil),
            ("一口就吃完了", "as soon as", nil),
            ("一眼就看出来", "as soon as", nil),
            ("就他一个人", "as little as", nil),
            ("我就要这个", "with regard to", nil),
        ]
        let jiuFails = jiu.filter { text, gloss, want in
            let n = card(text, "就", gloss)
            return want.map { !starts(n, $0) } ?? usage(n)
        }.map(\.0)
        // 得 in a phrase row: settled as the particle (de) with no model call only between a verb or
        // describing word and a description (`PhraseState.particleDe`); everything else goes to the
        // model: děi "have to" (老师得去开会, 我还得等) and dé (得了奖). A de sentence may go to the model
        // too: that costs a call, not a wrong card. What a row shows: "de" settled, "model", or "word"
        // when 得 is part of a longer word (来得及, 得到, 不得不). Includes an independent reviewer's 54.
        func deRow(_ text: String) -> String {
            let chars = Array(text)
            let row = PhraseState(selection: Selection(passage: chars, range: 0..<chars.count, bounds: nil, source: .focused, appName: nil), dict: dict)
            guard let t = row.tokens.first(where: { $0.text == "得" }) else { return "word" }
            let senses = dict.senses(for: "得")
            if case .rule(let c) = SenseChooser.settle("得", at: t.range, in: chars, senses: senses, tokens: row.tokens) {
                return senses[safe: c.senseNumber - 1]?.pinyin == "de5" ? "de" : "rule \(senses[safe: c.senseNumber - 1]?.pinyin ?? "?")"
            }
            return "model"
        }
        let dei = ["要不你先走吧我还得等一会儿", "货到了就得当即验货", "你也得去", "我们都得参加", "明天又得上班", "他明天才得走",
                   "人总得吃饭", "你必须得来", "这件事可得小心", "你一定得来", "这得花多少钱", "大家得早点来", "你还得再写一遍",
                   "那得看情况", "咱们得走了", "您得等一下",
                   "老师得去开会", "学生得交作业", "你们得走了", "我们还是得去", "看来得重新做", "可能得等很久", "明天得早起",
                   "今天晚上得加班", "这件事得慢慢来", "我不得不走", "你非得去不可", "大家都得来", "我只好得去", "钱还得快",
                   "他真得很好", "这次可得好好干", "妈妈得做饭", "公司得裁员", "病人得多休息", "你得先吃饭", "我们得赶紧走",
                   "孩子得上学", "这个得改一改", "谁得负责", "你自己得想办法", "他得等三天", "我们俩得谈谈", "王老师得出差",
                   "今年得努力", "现在得走", "早上得跑步", "他们得赔钱", "这得多少钱", "我恐怕得走了", "下次得注意",
                   "这事儿得问他", "那就得看你了", "真得好好想想"]
        let de = ["他跑得快", "她说得很好", "他长得高", "我听得懂", "最近忙得很", "今天累得不行", "他写得不错", "雨下得很大",
                  "你做得对", "他笑得很开心", "孩子们玩得很高兴", "她唱得真好听",
                  "他跑得更快", "他高兴得跳起来", "这本书写得真好", "他说得也对", "他起得早", "他来得太晚", "做得好",
                  "看得见", "病得很重"]
        let notDe = ["他得了第一名", "他得到了奖", "我们来得及", "她得了感冒", "他先得了第一名", "他就得了一个奖", "她才得知消息",
                     "便得了", "还得了"]
        let deiWrong = dei.filter { deRow($0) == "de" }.map { "\($0) (\(deRow($0)))" }
        let deWrong = de.filter { deRow($0).hasPrefix("rule") }.map { "\($0) (\(deRow($0)))" }
        let notDeWrong = notDe.filter { deRow($0) == "de" }
        let deByRule = de.filter { deRow($0) == "de" }.count
        // A model's de for 得 where the words around it rule the particle out becomes děi
        // (`PhraseState.correctedDe`, the mirror of the phrase rule): what a de pick turns into.
        func fromDe(_ text: String) -> String {
            let chars = Array(text), tokens = Segmenter.phrase(0..<chars.count, in: chars, dict: dict)
            guard let t = tokens.first(where: { $0.text == "得" }) else { return "word" }
            let senses = dict.senses(for: "得").forModel
            guard let de = senses.firstIndex(where: { $0.gloss.hasPrefix("structural particle") }) else { return "?" }
            let c = PhraseState.correctedDe(SenseChoice(senseNumber: de + 1, meaningHere: ""), senses: senses, at: t, in: tokens)
            return senses[c.senseNumber - 1].pinyin == "dei3" ? "dei" : "de"
        }
        let fromDeCases: [(String, String)] = [
            ("就得当即验货", "dei"), ("我得走了", "dei"), ("你得小心", "dei"), ("明天得早起", "dei"),
            ("他跑得很快", "de"), ("说得对", "de"), ("长得高", "word"), ("我们来得及", "word"), ("我听得懂", "word"),
        ]
        let fromDeWrong = fromDeCases.filter { fromDe($0.0) != $0.1 }.map { "\($0.0) \(fromDe($0.0))" }
            + de.filter { fromDe($0) == "dei" }.map { "\($0) dei" }
        // 的 and 了: the fixed line (de, le, liǎo) unless the character sits in a dictionary word that
        // reads it otherwise; then the card settles on that reading's meaning, or the model picks among
        // that reading's meanings. "-" is no fixed line.
        func fixed(_ raw: String) -> String {
            var chars: [Character] = [], lo = 0
            for c in raw { if c == "【" { lo = chars.count } else if c != "】" { chars.append(c) } }
            let w = String(chars[lo]), senses = dict.senses(for: w)
            if let g = GrammarWords.entry(w, in: chars, at: lo, dict: dict) { return g.reading }
            let reading = GrammarWords.readingInWord(w, in: chars, at: lo, dict: dict) ?? "?"
            if case .rule(let c) = SenseChooser.settle(w, at: lo..<(lo + 1), in: chars, senses: senses) { return "- \(reading) \(senses[c.senseNumber - 1].pinyin)" }
            return "- \(reading) model"
        }
        let fixedCases: [(String, String)] = [
            ("他【的】确不知道这件事。", "- di2 di2"), ("这次旅行的目【的】是放松。", "- di4 di4"), ("我们打【的】去吧。", "- di1 di1"),
            ("我很【了】解他。", "- liao3 model"), ("他【了】不起。", "- liao3 model"), ("这件事一目【了】然。", "- liao3 model"),
            ("这是我【的】书。", "de5"), ("我吃【了】饭。", "le5"), ("我受不【了】了。", "liao3"), ("这么远他走得【了】吗？", "liao3"),
            ("为【了】孩子。", "le5"), ("好【的】，没问题。", "de5"), ("他得【了】感冒。", "le5"), ("下雨【了】。", "le5"),
        ]
        let fixedWrong = fixedCases.filter { fixed($0.0) != $0.1 }.map { "\($0.0) \(fixed($0.0))" }
        // Before any pick (model reading, none, timed out), 了 in 了解 reads liǎo in the header and in Listen.
        let liaoUnpicked = { () -> (String, String) in
            let chars = Array("我很了解他。")
            let o = LookupState.opening(Segmenter.context(for: 2..<3, in: chars), dict: dict, origin: ReadOrigin(source: .focused, context: .block))
            return (o.state.headerPinyin, o.state.speech.text)
        }()
        let cases: [(Bool, String)] = [
            (jiuFails.isEmpty, "就 shows the right one of its two notes (failed: \(jiuFails.joined(separator: " ")))"),
            (deiWrong.isEmpty, "得 as děi is left to the model (settled as de: \(deiWrong.joined(separator: " ")))"),
            (deWrong.isEmpty && deByRule >= 8, "得 after a verb is settled as de or left to the model, and most settle (\(deByRule) of \(de.count); other rule: \(deWrong.joined(separator: " ")))"),
            (notDeWrong.isEmpty, "得 as dé is never settled as de (were: \(notDeWrong.joined(separator: " ")))"),
            (fromDeWrong.isEmpty, "a model's de for 得 becomes děi only where the words around it rule de out (wrong: \(fromDeWrong.joined(separator: " ")))"),
            (fixedWrong.isEmpty, "的 and 了 keep their fixed line except inside a word that reads them otherwise (wrong: \(fixedWrong.joined(separator: " ")))"),
            (liaoUnpicked == ("liao3", "了解"), "了 in 了解 with nothing picked reads liǎo and Listen says 了解 (got \(liaoUnpicked))"),
            (UsageNotes.followsTime(Array("他六点就"), at: 3) && !UsageNotes.followsTime(Array("这个就"), at: 2)
                && !UsageNotes.followsTime(Array("马上就"), at: 2) && !UsageNotes.followsTime(Array("就"), at: 0),
             "followsTime: 六点 yes; 这个, 马上 and nothing before no"),
            (!usage(card("我们下午开会", "会", "to meet")) && !usage(card("会议开始了", "会", "meeting; gathering")),
             "会 as \"to meet\" or \"meeting\" shows none"),
            (Segmenter.word(at: 5, in: Array("我们下午开会"), dict: dict)?.word == "开会" && Segmenter.word(at: 0, in: Array("会议开始了"), dict: dict)?.word == "会议",
             "开会 and 会议 are their own words, with no usage note"),
            (starts(card("我会游泳", "会", "to have the skill"), "For things that had to be learned") && starts(card("明天会下雨", "会", "likely"), "A prediction"),
             "会 as \"can\" and \"will\" shows its note for each"),
            (starts(card("我们都去", "都", "all; both"), "Comes after whoever") && starts(card("都十点了", "都", "already"), "都十点了 is"),
             "都 as \"all\" and \"already\" shows its note for each"),
            (usage(card("我去过北京", "过", "experienced action")), "我去过北京: 过 shows its usage note"),
            (!usage(card("我们过马路吧", "过", "to cross")), "过 as \"to cross\" shows none"),
            (card("这件事跟你没关系。", "关系", "guanxi")?.tag == "cultural_context", "a word with a sense note shows the sense note"),
            (card("他六点就来了", "就", nil) == nil && card("我会游泳", "会", nil) == nil, "while the pick is pending, none shows"),
            (usage(card("他買了兩本書", "兩", "two")) && !usage(card("他買了兩本書", "兩", "tael")), "traditional 兩 finds 两's note, on \"two\" only"),
            (starts(card("一只猫", "只", "classifier for birds"), "The counting word for animals")
                && starts(card("我只有十块", "只", "only; merely"), "我只有十块 is"), "只 has a note for each reading"),
            (phraseRow(), "a phrase row shows a usage note only on a settled pick, as the word card does"),
            (usageProblems(in: #"Softens a guess: 你是学生吧？ "You're a student, right?""#).isEmpty
                && usageProblems(in: #"Tea: 茶, "tea." You drink it."#).contains("a sentence starts with You")
                && usageProblems(in: "Tea: 茶, “tea” You drink it, \"tea\".").contains("a sentence starts with You")
                && usageProblems(in: #"Tea: 茶？ You drink it, "tea"."#).contains("a sentence starts with You")
                && usageProblems(in: #"Tea: 茶。You drink it, "tea"."#).contains("a sentence starts with You")
                && usageProblems(in: #"You drink it: 茶, "tea"."#).contains("a sentence starts with You"),
             "the lint flags a sentence of ours starting with You, never an English rendering in quotes"),
            (usageProblems(in: #"Complementary: 喝茶, "drink tea"."#).isEmpty && usageProblems(in: #"A complement: 喝茶, "drink tea"."#) == ["uses \"complement\""],
             "the lint's banned terms are whole words"),
            (usageProblems(in: #"Learners mix it up: 喝茶, "drink tea"."#) == ["uses \"learner\""] && usageProblems(in: #"A common Mistake: 喝茶, "drink tea"."#) == ["uses \"mistake\""]
                && usageProblems(in: #"It is easy to get wrong: 喝茶, "drink tea"."#) == ["uses \"easy to get wrong\""]
                && usageProblems(in: #"Mistaken: 喝茶, "no mistakes, beginner"."#).isEmpty,
             "the lint rejects talk of learners and mistakes, as whole words and outside quoted translations"),
            (usageProblems(in: #"Counts flat things: 一张纸, 两张票."#).isEmpty && usageProblems(in: #"把书放下 is "put the book down"."#).isEmpty
                && usageProblems(in: #"Tea is 茶, "tea"."#) == ["no Chinese example of two or more characters"],
             "the lint wants a Chinese example of two or more characters, with or without English after it"),
        ]
        for (ok, what) in cases where !ok { out.append("usage case failed: \(what)") }
        return out
    }

    /// The voice of notes/style.md: no imagined scenes or assumed feelings, no neat endings or
    /// soft filler, short.
    static func styleProblems(in note: String) -> [String] {
        var out: [String] = []
        if note.range(of: #"(^|[.!?]\s+)You\b"#, options: .regularExpression) != nil { out.append("a sentence starts with You") }
        let lower = note.lowercased()
        for phrase in ["you picture", "you hear", "you feel", "makes you feel", "you grew up", "imagine", "picture the",
                       "whole point", "no questions asked", "a wink", "stings", "quietly", "a small bow", "faint "]
            where lower.contains(phrase) {
            out.append("style: \"\(phrase.trimmingCharacters(in: .whitespaces))\"")
        }
        if note.count > 200 { out.append("long (\(note.count) characters)") }
        return out
    }

    /// A Markdown page for reviewing the pilot by eye.
    static func review(_ r: FetchReport, words: [PilotWord]) -> String {
        let tagged = Set(r.notes.map(\.word))
        let clean = r.notes.filter { $0.problems.isEmpty }
        // Opus 5.5 batch pricing: half of $4 / $20 per million tokens.
        let cost = Double(r.inputTokens) * 2 / 1e6 + Double(r.cacheWriteTokens) * 2.5 / 1e6
            + Double(r.cacheReadTokens) * 0.1 / 1e6 + Double(r.outputTokens) * 10 / 1e6
        var md = """
        # Longyan nuance notes: pilot review

        - Written by: \(r.inputTokens == 0 ? "Claude in a Claude Code session (no API calls)" : "`\(model)` via the Message Batches API")
        - Words: \(words.count) (\(words.filter { $0.kind == "idiom" }.count) idioms), senses judged: \(r.sensesTotal)
        - Notes written: \(r.notes.count) across \(tagged.count) words; \(clean.count) pass the checks, \(r.notes.count - clean.count) flagged
        - Failed requests: \(r.errored.count)

        """
        if r.inputTokens > 0 {
            md += "- Tokens: \(r.inputTokens) input, \(r.cacheWriteTokens) cache write, \(r.cacheReadTokens) cache read, \(r.outputTokens) output (approx. $\(String(format: "%.2f", cost)))\n"
        }
        if !r.errored.isEmpty { md += "\n## Failed\n\n" + r.errored.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        let flagged = r.notes.filter { !$0.problems.isEmpty }
        if !flagged.isEmpty {
            md += "\n## Flagged by the checks\n\n"
            for n in flagged { md += "- **\(n.word)** [\(Pinyin.marked(n.pinyin))] \(n.gloss) — *\(n.tag)* (\(n.problems.joined(separator: ", "))): \(n.note)\n" }
        }
        md += "\n## Notes\n\n"
        for n in clean {
            md += "- **\(n.word)** [\(Pinyin.marked(n.pinyin))] *\(n.gloss)* · \(n.tag == "cultural_context" ? "cultural context" : "lost in translation")  \n  \(n.note)\n"
        }
        let untagged = words.filter { !tagged.contains($0.word) }.map(\.word)
        md += "\n## Words with no note (\(untagged.count))\n\n" + untagged.joined(separator: " ") + "\n"
        return md
    }
}
