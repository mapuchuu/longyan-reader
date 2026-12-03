import AppKit
import Foundation
import LongyanCore

/// --edge FILE [ms]: the app's lookup path on a file of selections, without the screen. Each
/// JSON line is {"p": "passage with the 【selection】 marked", "src": "accessibility|clipboard|
/// service"}; without marks the whole passage is the selection. Prints one JSON line per
/// input with what the card would hold: the hint, or the status line, pinyin, pick, rows,
/// translation, and the speech, copy and Anki text. "png": path also draws the card.
/// It asks LookupPlan.make, as AppDelegate.show does, then LookupState.opening and CardWork.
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
            let src = ReadOrigin.Source(rawValue: obj["src"] as? String ?? "") ?? .focused   // "accessibility": focused
            let t0 = Date()
            let s0 = Selection(passage: passage, range: lo..<hi, bounds: nil, source: src, appName: "Edge")
            let trimmed = LookupPlan.cleaned(s0, dict: dict)
            out["trimmed"] = trimmed.text
            // Only when there is something to say, so outputs for Mandarin text stay as they were.
            if ![.mandarin, .noChinese].contains(trimmed.origin.kind) { out["textKind"] = trimmed.origin.kind.rawValue }
            if trimmed.origin.inTitleMarks { out["inTitleMarks"] = true }
            switch LookupPlan.make(s0, dict: dict) {
            case .refused(let why):
                out["hint"] = why.hint
                if why == .tooLong { out["count"] = trimmed.range.count }
                emit(out)
                continue
            case .word(let context, let origin):
                out["selected"] = context.word
                let opening = LookupState.opening(context, dict: dict, origin: origin)
                let state = opening.state
                out["kind"] = "word"; out["alone"] = origin.context != .block; out["sentence"] = context.sentence
                out["nSenses"] = state.senses.count
                // The card's pick, asked for as the app asks (CardWork), and let go as when the card closes.
                if opening.modelReady {
                    let pick = CardWork.shared.claimWord(context, senses: state.senses)
                    do { state.receive(try await pick.value) }
                    catch { state.pickFailed(error); out["error"] = String(describing: error) }
                    CardWork.shared.release(pick)
                } else {
                    CardWork.shared.claimNothing(context)
                }
                if let pp = opening.partPick, let c = try? await SenseChooser.choose(for: pp.context, senses: pp.senses) {
                    state.receivePartOf(c, senses: pp.senses)
                }
                switch state.phase {
                case .choosing: out["status"] = "Reading the sentence…"
                case .dictionaryOnly(let why) where why.isEmpty: break   // a word that came alone: no line
                case .dictionaryOnly(let why): out["status"] = why == Gloss.notInDictionary ? "Not in the dictionary" : "Dictionary order · \(why)"
                case .failed(let why): out["status"] = "Dictionary order · \(why)"
                case .chosen: out["status"] = state.kindLine ?? (state.choice?.viaTranslation == true ? "Picked to match the translation" : "chosen")
                }
                out["pinyin"] = Pinyin.marked(state.headerPinyin)
                out["tones"] = Pinyin.syllables(state.headerPinyin).map(\.tone)
                if let c = state.choice {
                    out["meaning"] = c.meaningHere; out["senseNumber"] = c.senseNumber
                    out["chosenGloss"] = state.senses[safe: c.senseNumber - 1]?.gloss ?? "?"
                    out["contextual"] = state.isContextual
                }
                if let n = state.shownNote { out[n.tag == StoredNote.usageTag ? "usage" : "note"] = n.shown }
                if let g = state.grammar { out["grammar"] = g.summary }
                if let c = state.choice, let conf = LocalModel.confidence(context.word, picked: c.senseNumber) { out["confidence"] = (conf * 100).rounded() / 100 }
                if let png = obj["png"] as? String {
                    try await CLI.writePNG(CardChrome(layout: CLI.renderLayout(.word)) { LookupView(state: state) }, to: URL(fileURLWithPath: png))
                }
                out["senses"] = state.senses.prefix(12).enumerated().map { "\($0 + 1). [\(Pinyin.marked($1.pinyin))] \(Gloss.listed($1.gloss))\($1.rare ? " (rare)" : "")" }
                if let p = state.partOf { out["partOf"] = "\(p.word) [\(Pinyin.marked(p.pinyin))] \(p.meaning ?? "-")" }
                out["speech"] = state.speech.text; out["speechHelp"] = state.speech.help
                if let p = state.speech.pinyin { out["speechPinyin"] = p }
                out["copy"] = state.copyText
                if let a = state.ankiNote {
                    out["anki"] = ["Chinese": a.chinese, "Pinyin": a.pinyin, "Meaning": a.meaning, "Sentence": a.sentence, "Dictionary": a.dictionary, "Note": a.note]
                } else { out["anki"] = NSNull() }
            case .phrase(let selection):
                out["selected"] = selection.text
                let prep = CardWork.shared.claimPhrase(selection, dict: dict)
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
                if let line = state.kindLine { out["status"] = line }
                out["nTokens"] = state.tokens.count
                out["rows"] = state.tokens.prefix(ModelPolicy.current.rowLimit).map { t -> String in
                    let senses = state.senses[t.id] ?? []
                    let py = Pinyin.marked(state.pinyin(t))
                    var flags = ""
                    if state.isGuess(t) { flags += " GUESS" }
                    if senses.isEmpty { flags += " NOENTRY" }
                    if !state.canOpen(t) { flags += " noopen" }
                    if let f = state.failures[t.id] { flags += " {\(f)}" }
                    if state.note(t)?.tag == StoredNote.usageTag { flags += " USAGE" }
                    return "\(t.text) [\(py)] \(state.gloss(t))\(flags)"
                }
                if state.tokens.count > ModelPolicy.current.rowLimit { out["hidden"] = "\(state.tokens.count - ModelPolicy.current.rowLimit) more words not shown" }
                out["speech"] = selection.text
                let pieces = state.speech.pieces.compactMap { p in p.pinyin.map { "\(p.text) \($0)" } }
                if !pieces.isEmpty { out["speechPieces"] = pieces }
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
