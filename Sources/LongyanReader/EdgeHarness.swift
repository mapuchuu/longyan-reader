import AppKit
import Foundation
import LongyanCore

/// --edge FILE [ms]: the app's lookup path on a file of selections, without the screen. Each
/// JSON line is {"p": "passage with the 【selection】 marked", "src": "accessibility|clipboard|
/// service"}; without marks the whole passage is the selection. Prints one JSON line per
/// input with what the card would hold: the hint, or the status line, pinyin, pick, rows,
/// translation, and the speech, copy and Anki text. "png": path also draws the card.
/// It follows the selection entries and AppDelegate.show by hand (trimmed, the 400 limit,
/// wholeWords, isOneWord, then LookupState.opening or PhrasePrep): keep it in step with them.
/// Nothing is written to History. Output is the same from run to run unless `ms` adds timings.
/// notes/edge-inputs holds input files and their saved outputs (scripts/edge-check.sh).
enum EdgeHarness {
    @MainActor static func run(_ file: String, timings: Bool = false) async throws {
        let dict = try CEDict.load()
        _ = await LocalModel.isAvailable()
        for line in try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let raw = obj["p"] as? String else { continue }
            var out: [String: Any] = ["in": raw]
            let chars = Array(raw)
            var passage: [Character] = [], lo = 0, hi = -1
            for c in chars {
                if c == "【" { lo = passage.count } else if c == "】" { hi = passage.count } else { passage.append(c) }
            }
            if hi < 0 { lo = 0; hi = passage.count }
            let src = Selection.Source(rawValue: obj["src"] as? String ?? "accessibility") ?? .accessibility
            let t0 = Date()
            let s0 = Selection(passage: passage, range: lo..<hi, bounds: nil, source: src, appName: "Edge")
            let trimmed = s0.trimmed()
            out["trimmed"] = trimmed.text
            guard trimmed.hasChinese else { out["hint"] = "No Chinese text in the selection"; emit(out); continue }
            guard trimmed.range.count <= AppDelegate.maxSelection else { out["hint"] = "That's a lot of text: select a sentence or two"; out["count"] = trimmed.range.count; emit(out); continue }
            let selection = trimmed.wholeWords(dict: dict)
            out["selected"] = selection.text
            if selection.isOneWord(dict: dict) {
                let context = Segmenter.context(for: selection.range, in: selection.passage)
                let alone = selection.isAlone, copied = selection.source != .accessibility
                let opening = LookupState.opening(context, dict: dict, alone: alone, copied: copied)
                let state = opening.state
                out["kind"] = "word"; out["alone"] = alone; out["sentence"] = context.sentence
                out["nSenses"] = state.senses.count
                if opening.modelReady {
                    do { state.receive(try await SenseChooser.choose(for: context, senses: state.senses)) }
                    catch { state.pickFailed(error); out["error"] = String(describing: error) }
                }
                if let pp = opening.partPick, let c = try? await SenseChooser.choose(for: pp.context, senses: pp.senses) {
                    state.receivePartOf(c, senses: pp.senses)
                }
                switch state.phase {
                case .choosing: out["status"] = "Reading the sentence…"
                case .dictionaryOnly(let why): out["status"] = why == Gloss.notInDictionary ? "Not in the dictionary" : "Dictionary order · \(why)"
                case .failed(let e): out["status"] = "Dictionary order · couldn't tell which meaning fits here"; out["failed"] = e
                case .chosen: out["status"] = state.choice?.viaTranslation == true ? "Picked to match the translation" : "chosen"
                }
                out["pinyin"] = Pinyin.marked(state.headerPinyin)
                out["tones"] = Pinyin.syllables(state.headerPinyin).map(\.tone)
                if let c = state.choice {
                    out["meaning"] = c.meaningHere; out["senseNumber"] = c.senseNumber
                    out["chosenGloss"] = state.senses[safe: c.senseNumber - 1]?.gloss ?? "?"
                    out["contextual"] = state.isContextual
                    if let n = NotesStore.note(context.word, state.senses[safe: c.senseNumber - 1]) { out["note"] = n.shown }
                }
                if let g = state.grammar { out["grammar"] = g.summary }
                if let c = state.choice, let conf = LocalModel.confidence(context.word, picked: c.senseNumber) { out["confidence"] = (conf * 100).rounded() / 100 }
                if let png = obj["png"] as? String {
                    try await CLI.writePNG(CardChrome(layout: CLI.renderLayout(.word)) { LookupView(state: state) }, to: URL(fileURLWithPath: png))
                }
                out["senses"] = state.senses.prefix(12).enumerated().map { "\($0 + 1). [\(Pinyin.marked($1.pinyin))] \(Gloss.listed($1.gloss))\($1.rare ? " (rare)" : "")" }
                if let p = state.partOf { out["partOf"] = "\(p.word) [\(Pinyin.marked(p.pinyin))] \(p.meaning ?? "-")" }
                out["speech"] = state.speech.text; out["speechHelp"] = state.speech.help
                out["copy"] = state.copyText
                if let a = state.ankiNote {
                    out["anki"] = ["Chinese": a.chinese, "Pinyin": a.pinyin, "Meaning": a.meaning, "Sentence": a.sentence, "Dictionary": a.dictionary, "Note": a.note]
                } else { out["anki"] = NSNull() }
            } else {
                let prep = PhrasePrep(selection, dict: dict)
                let state = PhraseState(selection: selection, dict: dict)
                state.follow(prep)
                await prep.finished()
                try? await Task.sleep(for: .milliseconds(120))
                out["kind"] = "phrase"
                if timings { out["translationMs"] = prep.translationMs }
                if let png = obj["png"] as? String {
                    try await CLI.writePNG(CardChrome(layout: CLI.renderLayout(.phrase)) { PhraseView(state: state) }, to: URL(fileURLWithPath: png))
                }
                out["context"] = Segmenter.translationContext(for: selection.range, in: selection.passage) ?? NSNull()
                out["translation"] = state.translation ?? NSNull()
                if let e = state.translationError { out["translationError"] = "No translation · \(e)" }
                out["nTokens"] = state.tokens.count
                out["rows"] = state.tokens.prefix(24).map { t -> String in
                    let senses = state.senses[t.id] ?? []
                    let py = Pinyin.marked(senses[safe: state.shownSense(t) ?? 0]?.pinyin ?? "")
                    var flags = ""
                    if state.isGuess(t) { flags += " GUESS" }
                    if senses.isEmpty { flags += " NOENTRY" }
                    if !state.canOpen(t) { flags += " noopen" }
                    if let f = state.failures[t.id] { flags += " {\(f)}" }
                    return "\(t.text) [\(py)] \(state.gloss(t))\(flags)"
                }
                if state.tokens.count > 24 { out["hidden"] = "\(state.tokens.count - 24) more words not shown" }
                out["speech"] = selection.text
                out["copy"] = state.copyText
                if let a = state.ankiNote { out["anki"] = ["Chinese": a.chinese, "Pinyin": a.pinyin, "Meaning": a.meaning, "Sentence": a.sentence] } else { out["anki"] = NSNull() }
            }
            if timings { out["ms"] = Int(Date().timeIntervalSince(t0) * 1000) }
            emit(out)
        }
    }

    private static func emit(_ o: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
        print(String(data: data, encoding: .utf8)!)
        fflush(stdout)
    }
}
