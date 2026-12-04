import Foundation

/// The trace's test (`LongyanReader --trace-check`): the line's type can't hold text, and what
/// real Chinese lookups write holds none. Everything goes to `folder`, a temporary one; the
/// model is never asked.
@MainActor
package enum TraceCheck {
    /// The lines it printed, and how many checks failed.
    package static func run(dict: CEDict, in folder: URL) async -> (report: [String], failures: Int) {
        var report: [String] = [], failures = 0
        func check(_ ok: Bool, _ what: String) {
            report.append((ok ? "ok    " : "FAIL  ") + what)
            if !ok { failures += 1 }
        }
        let fm = FileManager.default
        let lookups = folder.appendingPathComponent(Trace.fileName), counts = folder.appendingPathComponent(Trace.countsName)
        func lines() -> [[String: Any]] {
            ((try? Data(contentsOf: lookups)) ?? Data()).split(separator: UInt8(ascii: "\n")).compactMap {
                (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any]
            }
        }
        func total(_ c: Trace.Counter) -> Int { TraceFiles.readCounts(in: folder).values.reduce(0) { $0 + ($1[c.rawValue] ?? 0) } }
        func settle() async { try? await Task.sleep(for: .milliseconds(60)); Trace.flush() }

        // 1. The type: every stored value is a whole number, a true/false, a byte of the app's
        // identifier, or a name from a closed list.
        var full = TraceLine(day: .init(year: 2026, month: 12, day: 2), n: 1, trigger: .eye, app: .init("com.example.App"),
                             source: .accessibility, context: .block, sel: 2, ctx: 80, card: .word, calls: 1,
                             ms: .init(eye: 1, open: 2, pick: 3, translation: 4))
        full.hint = .noChinese; full.senses = 3; full.pick = .model; full.noPick = .noFit; full.note = .usage
        full.steps = .init([ReadStep(source: .focused, miss: .noRange), ReadStep(source: .selectedOnly, miss: nil)]); full.tries = 2; full.readMs = 5
        full.pieces = 1; full.unknown = 0; full.ambiguous = 1; full.picked = 1; full.missed = 0; full.translated = true; full.prepared = true
        var leaves = 0, textFields: [String] = []
        func walk(_ value: Any, _ path: String) {
            if value is String || value is Substring || value is Character || value is [Character] || value is Data || value is URL || value is Date {
                textFields.append(path); return
            }
            if value is Int || value is Bool || value is UInt8 { leaves += 1; return }
            let m = Mirror(reflecting: value)
            switch m.displayStyle {
            case .struct?, .optional?, .collection?:
                for c in m.children { walk(c.value, path + "." + (c.label ?? "[]")) }
            case .enum? where m.children.isEmpty:
                leaves += 1   // a case with no payload
            default:
                textFields.append(path + " (\(type(of: value)))")
            }
        }
        walk(full, "TraceLine")
        check(textFields.isEmpty && leaves >= 20, "TraceLine has no field that can hold text (\(leaves) values walked\(textFields.isEmpty ? "" : "; found " + textFields.joined(separator: ", ")))")
        check(TraceLine.AppID("微信 读书\n我等一下再给你打电话").isEmpty, "an app name in Chinese is dropped")
        check(TraceLine.AppID("com.tencent.xinWeChat").ascii.count == 21 && TraceLine.AppID(String(repeating: "a", count: 300)).ascii.count == 64,
              "an app identifier is kept, 64 characters at most")
        check(TraceLine.Refusal(message: "我等一下再给你打电话") == .other, "a hint's wording is kept only as one of the known hints")

        #if !os(Windows)
        // The day is the reader's local day, even when Foundation's own zone is UTC, as Swift's
        // can be on Windows (at 01:39 on the 3rd in UTC+8 the trace wrote the 2nd).
        let savedZone = NSTimeZone.default, savedTZ = getenv("TZ").map { String(cString: $0) }
        NSTimeZone.default = TimeZone(secondsFromGMT: 0)!
        setenv("TZ", "Asia/Shanghai", 1); tzset()
        let east = TraceLine.Day(Date(timeIntervalSince1970: 1_796_233_140))   // 2026-12-02 17:39 UTC
        setenv("TZ", "America/Los_Angeles", 1); tzset()
        let west = TraceLine.Day(Date(timeIntervalSince1970: 1_796_277_600))   // 2026-12-03 06:00 UTC
        let cutoff = TraceFiles.cutoff(.init(year: 2026, month: 12, day: 3))
        if let savedTZ { setenv("TZ", savedTZ, 1) } else { unsetenv("TZ") }
        tzset()
        NSTimeZone.default = savedZone
        check(east == .init(year: 2026, month: 12, day: 3) && west == .init(year: 2026, month: 12, day: 2) && cutoff == .init(year: 2026, month: 11, day: 4),
              "the day is the local day, not UTC: 01:39 in UTC+8 is \(String(decoding: east.key, as: UTF8.self)), 22:00 in UTC-8 is \(String(decoding: west.key, as: UTF8.self)); 30 days back from 2026-12-03 is \(String(decoding: cutoff.key, as: UTF8.self))")
        #endif

        // 2. Off until started: nothing is written.
        Trace.reset()
        try? fm.removeItem(at: folder)
        let passage = Array("他靠关系找到了工作。我等一下再给你打电话，好吗？")
        func word(_ lo: Int, _ hi: Int, source: ReadOrigin.Source = .focused, in p: [Character]? = nil) -> Selection {
            Selection(passage: p ?? passage, range: lo..<hi, bounds: nil, source: source, appName: "微信")
        }
        func openWord(_ s: Selection, _ trigger: TraceLine.Trigger, answer: Int? = 1) {
            Trace.begin(trigger)
            Trace.reading(s)
            let s = s.wholeWords(dict: dict)
            let state = LookupState.opening(Segmenter.context(for: s.range, in: s.passage), dict: dict, origin: s.wordOrigin).state
            Trace.opened(state)
            if state.phase == .choosing, let answer { state.receive(SenseChoice(senseNumber: min(answer, max(1, state.senses.count)), meaningHere: "这里的意思")) }
        }
        openWord(word(2, 4), .eye)
        Trace.eyeShown(readable: true); Trace.eyeClicked()
        await settle()
        check(!fm.fileExists(atPath: folder.path), "nothing is written before the trace is started")

        // 3. Real lookups of Chinese text, then the files as written.
        var clock = Date(timeIntervalSince1970: 1_796_000_000)
        Trace.now = { clock }
        Trace.currentApp = { TraceLine.AppID("com.example.Reader") }
        Trace.start(in: folder)
        guard let home = Trace.directory, home.path != TraceFolderGuard.realMac else {
            return (report + ["FAIL  the check would write to the real trace folder"], failures + 1)
        }
        Trace.eyeShown(readable: true); clock += 0.8; Trace.eyeClicked()
        // 关系, with its sentence: the reader tried twice and one source passed before it was found.
        let tried = [ReadStep(source: .focused, miss: .noRange), ReadStep(source: .selectedOnly, miss: nil)]
        openWord(Selection(passage: passage, range: 2..<4, bounds: nil,
                           origin: ReadOrigin(source: .focused, context: .block, steps: tried, tries: 2, readMs: 23, app: "微信")), .eye)
        await settle()
        Trace.begin(.hotkey); Trace.reading(pointerIn: passage.count)   // the word under the pointer
        Trace.opened(LookupState.opening(Segmenter.context(for: 7..<9, in: passage), dict: dict).state)
        await settle()
        openWord(word(0, 2, source: .clipboard, in: Array("关系")), .eye)      // copied: the word only
        await settle()
        openWord(word(0, 2, source: .service, in: Array("打电话")), .service)
        await settle()
        Trace.begin(.eye)                                            // a phrase card
        let phrase = word(10, 20)
        Trace.reading(phrase)
        let phraseState = PhraseState(selection: phrase, dict: dict)
        Trace.opened(phraseState, nil)
        await settle()
        Trace.begin(.hotkey); Trace.unread([ReadStep(source: .focused, miss: .noFocus), ReadStep(source: .clipboard, miss: .copiedNothing)], tries: 1, readMs: 412)
        Trace.hint("No Chinese text in the selection")
        Trace.begin(.hotkey); Trace.hint("我等一下再给你打电话")
        Trace.begin(.eye); Trace.reading(word(0, passage.count)); Trace.hint("That's a lot of text: select a sentence or two")
        // History off: the app is left out.
        Trace.currentApp = { nil }
        openWord(word(2, 4), .hotkey)
        await settle()
        Trace.currentApp = { TraceLine.AppID("com.example.Reader") }

        let written = lines()
        check(written.count == 9, "9 lookups wrote 9 lines (\(written.count))")
        let bytes = ((try? Data(contentsOf: lookups)) ?? Data()) + ((try? Data(contentsOf: counts)) ?? Data())
        check(!bytes.isEmpty && bytes.allSatisfy { $0 < 0x80 }, "both files are plain ASCII: no Chinese character in \(bytes.count) bytes")
        let closed: [String: Set<String>] = [
            "trigger": Set(TraceLine.Trigger.allCases.map(\.rawValue)), "source": Set(TraceLine.Source.allCases.map(\.rawValue)),
            "context": Set(TraceLine.Context.allCases.map(\.rawValue)), "card": Set(TraceLine.Card.allCases.map(\.rawValue)),
            "hint": Set(TraceLine.Refusal.allCases.map(\.rawValue)), "pick": Set(TraceLine.Pick.allCases.map(\.rawValue)),
            "noPick": Set(TraceLine.NoPick.allCases.map(\.rawValue)), "note": Set(TraceLine.Note.allCases.map(\.rawValue)),
        ]
        var bad: [String] = []
        for l in written {
            for (k, v) in l {
                if !TraceLine.keys.contains(k) { bad.append("key \(k)"); continue }
                if let text = v as? String {
                    if k == "day" { if text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil { bad.append("day") } }
                    else if k == "app" { if text.range(of: #"^[A-Za-z0-9._-]{0,64}$"#, options: .regularExpression) == nil { bad.append("app") } }
                    else if closed[k]?.contains(text) != true { bad.append("\(k) = a value outside its list") }
                } else if k == "steps" {
                    // "source:miss" or "source:found", both halves from their lists.
                    let sources = Set(ReadOrigin.Source.allCases.map(\.rawValue)), misses = Set(ReadMiss.allCases.map(\.rawValue) + ["found"])
                    guard let steps = v as? [String], steps.allSatisfy({ step in
                        let half = step.split(separator: ":").map(String.init)
                        return half.count == 2 && sources.contains(half[0]) && misses.contains(half[1])
                    }) else { bad.append("steps = a value outside its lists"); continue }
                } else if k == "ms" {
                    guard let ms = v as? [String: Any] else { bad.append("ms"); continue }
                    for (mk, mv) in ms where !TraceLine.timingKeys.contains(mk) || !(mv is Int) { bad.append("ms.\(mk)") }
                } else if !(v is Int) && !(v is Bool) {   // JSON numbers and true/false
                    bad.append("\(k) is not a number")
                }
            }
        }
        check(bad.isEmpty, "every key is in the table and every value is a number, true/false, or a name from its list\(bad.isEmpty ? "" : ": " + bad.joined(separator: ", "))")
        func field(_ i: Int, _ k: String) -> String { written.indices.contains(i) ? "\(written[i][k] ?? "-")" : "?" }
        check(field(0, "trigger") == "eye" && field(0, "source") == "accessibility" && field(0, "context") == "block" && field(0, "sel") == "2"
              && field(0, "ctx") == "\(passage.count)" && field(0, "app") == "com.example.Reader" && (written.first?["ms"] as? [String: Any])?["eye"] as? Int == 800,
              "a word read with its sentence: eye, accessibility, block, 2 of \(passage.count) characters, 800 ms from eye to click")
        check((written.first?["steps"] as? [String]) == ["focused:noRange", "selectedOnly:found"] && field(0, "tries") == "2" && field(0, "readMs") == "23",
              "how it was read: the sources tried and why one passed, 2 tries, 23 ms")
        check((written.indices.contains(5) ? written[5]["steps"] as? [String] : nil) == ["focused:noFocus", "clipboard:copiedNothing"] && field(5, "source") == "none"
              && field(6, "steps") == "-", "a hint with nothing read says why each source passed; the next lookup doesn't inherit it")
        check(field(1, "source") == "pointer" && field(1, "trigger") == "hotkey" && field(1, "sel") == "2", "the word under the pointer: hotkey, pointer")
        check(field(2, "source") == "clipboard" && field(2, "context") == "none", "a copied word: clipboard, no context")
        check(field(3, "source") == "service" && field(3, "trigger") == "service", "a word from Services: service")
        check(field(4, "card") == "phrase" && (written.indices.contains(4) ? written[4]["pieces"] as? Int : nil) == phraseState.tokens.count,
              "a phrase card: \(phraseState.tokens.count) rows")
        check(field(5, "hint") == "noChinese" && field(6, "hint") == "other" && field(7, "hint") == "tooLong" && field(7, "sel") == "\(passage.count)", "hints are named, not quoted")
        check(field(8, "app") == "", "with lookup history off the app is left out")
        check(written.enumerated().allSatisfy { $1["n"] as? Int == $0 + 1 }, "lines are numbered within the day")
        #if !os(Windows)
        let modes = [lookups, counts].map { (try? fm.attributesOfItem(atPath: $0.path)[.posixPermissions] as? Int) ?? 0 }
        check(modes == [0o600, 0o600], "both files are readable by this account only")
        #endif

        // 4. The eye: shown, stayed past the dwell, clicked.
        let shownBefore = total(.eyeShown), stayedBefore = total(.eyeStayed), clickedBefore = total(.eyeClicked)
        Trace.eyeShown(readable: true); clock += 0.1; Trace.eyeHidden()                 // gone at once
        Trace.eyeShown(readable: true); clock += 1; Trace.eyeHidden()                   // stayed
        Trace.eyeShown(readable: true); clock += 0.1; Trace.eyeClicked()                // clicked at once
        Trace.eyeShown(readable: false); clock += 6; Trace.eyeHidden()                  // unreadable, left by itself
        Trace.eyeHidden(); Trace.eyeClicked()                                           // no eye up: counts nothing
        Trace.flush()
        check(total(.eyeShown) - shownBefore == 4 && total(.eyeStayed) - stayedBefore == 3 && total(.eyeClicked) - clickedBefore == 1
              && total(.eyeShownUnreadable) == 1 && total(.eyeTimedOut) == 1,
              "4 eyes: shown 4, stayed past \(Trace.dwell) s 3, clicked 1, unreadable 1, left by itself 1")

        // 5. The same word at the same place, looked up again.
        let again = Array("我想打开窗户，可是打不开。")
        func pick(_ n: Int) async {
            Trace.begin(.eye)
            let s = LookupState(context: Segmenter.context(for: 2..<4, in: again), senses: dict.senses(for: "打开"), phase: .choosing)
            Trace.opened(s)
            s.receive(SenseChoice(senseNumber: n, meaningHere: "打开"))
            await settle()
        }
        await pick(1); await pick(1); await pick(2)
        check(total(.repickSame) >= 1 && total(.repickDiffers) == 1, "looked up again: same pick \(total(.repickSame)), a different pick \(total(.repickDiffers))")
        let countsText = String(decoding: (try? Data(contentsOf: counts)) ?? Data(), as: UTF8.self)
        let names = Set(Trace.Counter.allCases.map(\.rawValue))
        let countKeys = TraceFiles.readCounts(in: folder).values.flatMap(\.keys)
        check(!countKeys.isEmpty && countKeys.allSatisfy(names.contains) && !countsText.contains("打开"), "counts.json holds only the named totals")

        // 5b. Which note the card showed, by kind and never by text.
        func noted(_ text: String, _ at: Range<Int>, _ word: String, _ gloss: String) async -> String {
            Trace.begin(.eye)
            let senses = dict.senses(for: word)
            let s = LookupState(context: Segmenter.context(for: at, in: Array(text)), senses: senses, phase: .choosing)
            Trace.opened(s)
            s.receive(SenseChoice(senseNumber: (senses.firstIndex { $0.gloss.contains(gloss) } ?? 0) + 1, meaningHere: word))
            await settle()
            return lines().last.map { $0["note"] as? String ?? "absent" } ?? "?"
        }
        let usage = await noted("他六点就来了", 3..<4, "就", "as soon as")
        let sense = await noted("这件事跟你没关系。", 6..<8, "关系", "guanxi")
        let none = await noted("我想打开窗户。", 2..<4, "打开", "to open")
        let noteText = String(decoding: (try? Data(contentsOf: lookups)) ?? Data(), as: UTF8.self)
        check(usage == "usage" && sense == "sense" && none == "absent" && !noteText.contains("expected") && !noteText.contains("guanxi"),
              "the note a card showed is named, not quoted: usage \(usage), sense \(sense), none \(none)")

        // 6. Paused (the usage simulation): nothing more.
        let before = lines().count
        Trace.paused = { true }
        openWord(word(2, 4), .eye); Trace.eyeShown(readable: true); Trace.eyeClicked()
        await settle()
        check(lines().count == before && total(.eyeShown) - shownBefore == 4, "nothing is written while paused")
        Trace.paused = { false }

        // 7. The cap: 30 days and 5,000 lines.
        let template = (try? Data(contentsOf: lookups))?.split(separator: UInt8(ascii: "\n")).first.map { Data($0) } ?? Data()
        let today = TraceLine.Day(clock)
        let old = Data(String(decoding: template, as: UTF8.self).replacingOccurrences(of: String(decoding: today.key, as: UTF8.self), with: "2026-01-01").utf8)
        var big = Data()
        for i in 0..<5_200 { big.append(i < 50 ? old : template); big.append(UInt8(ascii: "\n")) }
        try? big.write(to: lookups)
        TraceFiles.trim(in: folder, today: today)
        let kept = lines()
        check(kept.count == Trace.keepLines && !kept.contains { $0["day"] as? String == "2026-01-01" }, "trimmed to \(Trace.keepLines) lines, none older than \(Trace.keepDays) days (\(kept.count) kept of 5200)")

        // 8. Clear History takes the trace with it.
        Trace.clear(); Trace.flush()
        check(!fm.fileExists(atPath: lookups.path) && !fm.fileExists(atPath: counts.path), "Clear History deletes both files")
        Trace.reset()
        return (report, failures)
    }
}

/// The folder a test must never write to.
enum TraceFolderGuard {
    static var realMac: String {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LongyanReader/Trace").path) ?? ""
    }
}
