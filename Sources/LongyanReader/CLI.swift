import AppKit
import Foundation
import LongyanCore
import PDFKit
import SwiftUI

/// Command-line modes for testing the pipeline without the hotkey or screen.
///   --status [all]   (LONGYAN_STATUS=<state> forces a state, here and in the app)
///   --menu | --render-menu <out.png>   (the menu bar menu's lines, as text or a picture)
///   --lookup "<passage>" <word-or-character-index>
///   --phrase "<text>"
///   --render "<passage>" <word> <out.png>
///   --render-phrase "<text>" <out.png> [word-to-expand]
///   --show <card.json> <x> <y>   (a live card from a saved card JSON, for filming: CardShow.swift)
///   --site-json "<sentence>"   (everything longyan.app's demo cards show, as JSON)
///   --site-words "<sentence>"  (the same for just its words, for the hero's eye)
///   --parts "<sentence>"       (the translation of every run of its words, in the sentence)
///   --bench FILE | --bench-reload N FILE   (counts and times the model's requests: Bench.swift)
enum CLI {
    /// Keeps the main thread free (SwiftUI rendering needs it) and exits when done.
    static func run(_ args: [String]) -> Never {
        // LONGYAN_BREAKER swaps the tokenizer for these modes only (Segmenter.swift, BreakerSwitch).
        BreakerSwitch.apply()
        Task { @MainActor in
            do { try await dispatch(args) } catch { print("error:", error.localizedDescription) }
            exit(0)
        }
        // Not dispatchMain(): it exits the main thread, and AppKit then refuses to draw.
        while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
    }

    /// --pressure FILE [wait]: translates the 【】 lines of FILE, then checks what memory pressure
    /// and the idle clock free, and that the answers are the same after each.
    /// Without `wait` it runs the handler's work directly, as if macOS had sent the notice, in
    /// the cases below, and says for each whether the model did what the policy says
    /// (`ModelPolicy`: relief(warning), pressureHoldOff, idleUnload). The waits are real, so
    /// with the table's own values (20 s unused, 60 s hold-off) it takes about three minutes;
    /// LONGYAN_PRESSURE_IDLE and LONGYAN_PRESSURE_HOLDOFF shorten them. The idle clock's
    /// cases run when LONGYAN_IDLE_UNLOAD is 2 to 10 seconds.
    /// With `wait` it waits for macOS's own notices (`sudo memory_pressure -S -l warn`, then
    /// `-l critical`) and reports each change.
    @MainActor private static func pressureTest(_ args: [String]) async throws {
        let dict = try CEDict.load()
        let lines = try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n").map(String.init)
        func selections() -> [Selection] {
            lines.compactMap { s in
                let passage = Array(s.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: ""))
                guard let a = s.firstIndex(of: "【"), let b = s.firstIndex(of: "】") else { return nil }
                let lo = s.distance(from: s.startIndex, to: a), hi = s.distance(from: s.startIndex, to: b) - 1
                return Selection(passage: passage, range: Segmenter.wholeWords(lo..<hi, in: passage, dict: dict), bounds: nil, source: .focused, appName: nil)
            }
        }
        func translateAll() async -> [String] {
            var out: [String] = []
            for s in selections() {
                out.append((try? await LocalModel.translate(s.text, context: Segmenter.translationContext(for: s.range, in: s.passage), dict: dict)) ?? "")
            }
            return out
        }
        func memoryMB() -> (footprint: Double, resident: Double) {
            var info = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
            return kr == KERN_SUCCESS ? (Double(info.phys_footprint) / 1e6, Double(info.resident_size) / 1e6) : (-1, -1)
        }
        /// The model's queue has nothing in hand (memoryState waits for it), off the main thread.
        func modelIdle() async -> (loaded: Bool, states: Int, stateMB: Double) {
            await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: EmbeddedModel.shared.memoryState()) } }
        }
        func show(_ label: String) async -> String {
            let m = await modelIdle()
            let mem = memoryMB()
            let line = String(format: "%@: model %@ (%@), %d saved states (%.0f MB), footprint %.0f MB, resident %.0f MB", label, m.loaded ? "loaded" : "not loaded",
                              EmbeddedModel.shared.state.text, m.states, m.stateMB, mem.footprint, mem.resident)
            FileHandle.standardError.write(Data((line + "\n").utf8)); return line
        }
        // The model's states as it publishes them, so each case can print the path it took;
        // and what the app's status made of them (the menu's top line reads it).
        let seen = StateLog()
        EmbeddedModel.onStateChange = { seen.add($0) }
        var statuses: [String] = []
        StatusCenter.shared.onChange = { status in
            let line = status.sentence ?? "(\(status.model.code): no line)"
            if statuses.last != line { statuses.append(line) }
        }

        StatusCenter.shared.set(dictionary: .ready(entries: dict.entryCount))
        // A warm-up alone, as an eye makes it: the load's outcome reaches the status with no
        // request made. A file that won't load ends the run here, with its reason.
        _ = await LocalModel.isAvailable()
        LocalModel.warmUp()
        let warmed = await modelIdle()
        try await Task.sleep(for: .milliseconds(100))
        print("#warm-up\tmodel \(EmbeddedModel.shared.state.text)\tstates: \(seen.take())\tstatus said: \(statuses.isEmpty ? "nothing" : statuses.joined(separator: " > "))")
        guard warmed.loaded else { print("pressure: the model didn't load"); return }

        let first = await translateAll()
        _ = await show("after \(lines.count) translations")
        if args.count > 3, args[3] == "wait" {
            if ProcessInfo.processInfo.environment["LONGYAN_IDLE_UNLOAD"] != "0" { print("set LONGYAN_IDLE_UNLOAD=0, or the idle unload looks like pressure") }
            FileHandle.standardError.write(Data("waiting for memory pressure (ctrl-C to stop)\n".utf8))
            var last = ""
            while true {
                try await Task.sleep(for: .seconds(1))
                let m = await modelIdle()
                let now = "\(m.loaded) \(m.states)"
                if now != last { if !last.isEmpty { _ = await show("changed at \(Date().formatted(date: .omitted, time: .standard))") }; last = now }
            }
        }

        let policy = ModelPolicy.current
        let warning = policy.relief(.warning), holdOff = policy.pressureHoldOff
        print("#pressure\tprofile \(MachineProfile.current.kind.rawValue)\twarning: \(policy.lines.first { $0.name == "relief(warning)" }?.value ?? "?")\thold-off \(Int(holdOff)) s"
              + "\tidle unload \(policy.idleUnload.isFinite ? "\(Int(policy.idleUnload)) s" : "never")")
        var failed = 0
        /// One case: what the model should be, what it is, the states it went through.
        func expect(_ name: String, loaded: Bool, states: Int? = nil) async {
            let m = await modelIdle()
            let ok = m.loaded == loaded && (states == nil || m.states == states!)
            if !ok { failed += 1 }
            print("\(ok ? "ok    " : "FAILED")\t\(name)\tmodel \(m.loaded ? "loaded" : "not loaded") (\(EmbeddedModel.shared.state.text)), \(m.states) saved states"
                  + "\texpected \(loaded ? "loaded" : "not loaded")\(states.map { ", \($0) saved states" } ?? "")\tstates: \(seen.take())")
        }
        func same(_ name: String) async {
            let again = await translateAll()
            if again != first { failed += 1 }
            print("\(again == first ? "ok    " : "FAILED")\t\(name)\tanswers \(again == first ? "identical" : "differ: \(zip(first, again).filter { $0 != $1 }.count) of \(first.count)")\tstates: \(seen.take())")
        }
        func wait(_ seconds: Double, _ why: String) async {
            FileHandle.standardError.write(Data(String(format: "waiting %.0f s: %@\n", seconds, why).utf8))
            try? await Task.sleep(for: .seconds(seconds))
        }
        _ = seen.take()

        // The idle clock's cases need a clock of a few seconds, which would let the model go in
        // the middle of the pressure cases' waits: one or the other in a run.
        let idleCases = policy.idleUnload >= 2 && policy.idleUnload <= 10
        if !idleCases {
        // 1. A warning while the reader is mid-lookup: the saved states go, the model stays.
        EmbeddedModel.shared.simulatePressure(critical: false)
        await expect("warning just after use", loaded: true, states: 0)
        await same("translated again")

        if case .unloadIfIdle(let idle) = warning {
            // 2. A warning when nothing has used the model for a while: the model goes.
            await wait(idle + 1, "until the model counts as unused")
            EmbeddedModel.shared.simulatePressure(critical: false)
            await expect("warning after \(Int(idle)) s unused", loaded: false, states: 0)
            // 3. In the hold-off an eye, and the pointer on it, load nothing and start nothing.
            if holdOff >= 3, let s = selections().first {
                let before = EmbeddedModel.jobCounts
                CardWork.shared.eyeShown(s, dict: dict)
                CardWork.shared.eyeHovered()
                LocalModel.warmUp()
                try? await Task.sleep(for: .seconds(1))
                let after = EmbeddedModel.jobCounts
                await expect("an eye in the hold-off (requests asked: \(after.asked - before.asked))", loaded: false)
                if after.asked != before.asked { failed += 1; print("FAILED\twork started before a click in the hold-off") }
                CardWork.shared.eyeGone()
            }
            // 4. A card the reader asks for loads it, with the same answers.
            await same("a card asked for in the hold-off")
            await expect("after that card", loaded: true)
            // 5. Loaded again after pressure: a second warning, though unused long enough, leaves it.
            if holdOff > idle + 2 {
                await wait(idle + 1, "until the model counts as unused again")
                EmbeddedModel.shared.simulatePressure(critical: false)
                await expect("a second warning inside the hold-off", loaded: true, states: 0)
                await same("translated again")
            }
            // 6. Past the hold-off: a warning takes an unused model again, and now an eye may load it.
            await wait(max(holdOff, idle) + 1, "until the hold-off since that load is over")
            EmbeddedModel.shared.simulatePressure(critical: false)
            await expect("a warning after the hold-off", loaded: false, states: 0)
            await wait(holdOff + 0.5, "until an eye may load the model")
            LocalModel.warmUp()
            await expect("an eye's warm-up after the hold-off", loaded: true)
            await same("translated again")
        } else {
            // This profile's warning frees the saved states only, however long the model is unused.
            await wait(3, "a pause, as if unused")
            EmbeddedModel.shared.simulatePressure(critical: false)
            await expect("warning after a pause (this profile drops states only)", loaded: true, states: 0)
            await same("translated again")
        }

        // 7. Critical: the model goes at once, mid-use or not.
        EmbeddedModel.shared.simulatePressure(critical: true)
        await expect("critical just after use", loaded: false, states: 0)
        // Work started before a click that reaches the model in the hold-off (an eye's pick or
        // the rows after its translation, on their way when the notice came): dropped, and
        // nothing loads. Only what a reader asks for loads it (review 30, N6).
        if holdOff >= 3, let s = selections().first {
            let before = EmbeddedModel.jobCounts
            let answer = try? await ModelJob.$level.withValue(.prepared) {
                try await LocalModel.translate(s.text, context: Segmenter.translationContext(for: s.range, in: s.passage), dict: dict)
            }
            let after = EmbeddedModel.jobCounts
            await expect("work started before a click, reaching the model in the hold-off (\(answer == nil ? "dropped" : "answered"), loads \(after.loads - before.loads))", loaded: false)
        }
        await same("translated again")
        print("skipped\tidle clock cases (a run of their own: LONGYAN_IDLE_UNLOAD=4)")
        }

        // 8. The idle clock counts from what a reader asked for, not from work on a guess.
        if idleCases, let s = selections().first {
            let idle = policy.idleUnload
            _ = await translateAll()                       // asked: the clock starts
            let asked = Date()
            _ = seen.take()
            // Work on a guess every second until the clock has run out: it doesn't keep the model.
            var letGo = false
            while Date().timeIntervalSince(asked) < idle + 3, !letGo {
                _ = try? await ModelJob.$level.withValue(.prepared) {
                    try await LocalModel.translate(s.text, context: Segmenter.translationContext(for: s.range, in: s.passage), dict: dict)
                }
                try? await Task.sleep(for: .seconds(1))
                letGo = EmbeddedModel.shared.state == .unloaded(.idle)
            }
            let took = Date().timeIntervalSince(asked)
            if !letGo { failed += 1 }
            print("\(letGo ? "ok    " : "FAILED")\tidle clock: work on a guess every second since the last thing asked\tmodel \(EmbeddedModel.shared.state.text) after \(Int(took.rounded())) s"
                  + "\texpected let go, idle, \(Int(idle)) to \(Int(idle) + 1) s after\tstates: \(seen.take())")
            await same("translated again")
            // Asked for every second: the model stays past the clock.
            let from = Date()
            while Date().timeIntervalSince(from) < idle + 2 {
                _ = try? await LocalModel.translate(s.text, context: Segmenter.translationContext(for: s.range, in: s.passage), dict: dict)
                try? await Task.sleep(for: .seconds(1))
            }
            await expect("idle clock: asked every second for \(Int(idle) + 2) s", loaded: true)
            print("skipped\tpressure cases (a run of their own, without a short LONGYAN_IDLE_UNLOAD)")
        }
        print(failed == 0 ? "pressure: passed" : "pressure: \(failed) FAILED")
    }

    /// The model's states as published, for --pressure: "loading > ready > busy > ready".
    private final class StateLog: @unchecked Sendable {
        private let lock = NSLock()
        private var states: [(word: String, times: Int)] = []
        func add(_ s: ModelState) {
            lock.withLock {
                let word = s.isBusy ? "busy" : s.text
                if states.last?.word == word { return }
                // A run of requests, ready between each, is one "busy ×n".
                if word == "busy", states.count >= 2, states[states.count - 1].word == "ready", states[states.count - 2].word == "busy" {
                    states.removeLast()
                    states[states.count - 1].times += 1
                    return
                }
                states.append((word, 1))
            }
        }
        func take() -> String {
            lock.withLock {
                let t = states.isEmpty ? "no change" : states.map { $0.times > 1 ? "\($0.word) ×\($0.times)" : $0.word }.joined(separator: " > ")
                states = []
                return t
            }
        }
    }

    @MainActor private static func downloadTest(_ args: [String]) async {
        guard ModelDownloader.testFolder != nil else { print("set LONGYAN_DOWNLOAD_TEST=folder first"); return }
        let d = ModelDownloader.shared, t = Date()
        var shown = -1
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var resumed = false
            d.observe {
                switch d.state {
                case .downloading(let p) where Int(p * 20) != shown:
                    shown = Int(p * 20); print(String(format: "%3.0f%%  %.0f s", p * 100, Date().timeIntervalSince(t)))
                case .verifying: print("verifying")
                case .done, .failed:
                    if !resumed { resumed = true; done.resume() }
                default: break
                }
            }
            d.start()
            if args.count > 2, let n = Double(args[2]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + n) {
                    print("stopping"); d.cancel(); print("starting again"); d.start()
                }
            }
        }
        print("\(d.state) in \(Int(Date().timeIntervalSince(t))) s")
    }

    private static func dispatch(_ args: [String]) async throws {
        switch args[1] {
        case "--pressure" where args.count >= 3:
            try await pressureTest(args)
        case "--prefix-check":
            // The kept prompt starts' rules (PrefixStore), on made-up starts: no model.
            let failed = PrefixStore.check()
            for f in failed { print("FAILED  \(f)") }
            print(failed.isEmpty ? "prefix check: passed" : "prefix check: \(failed.count) failed")
        case "--download":
            // With LONGYAN_DOWNLOAD_TEST=folder. `--download N` stops after N seconds and starts
            // again, to test resuming.
            await downloadTest(args)
        case "--status":
            let t = Date()
            let dict = try CEDict.load()
            print("dictionary: \(dict.entryCount) entries, longest word \(dict.maxWordLength) chars, loaded in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            print("sense chooser: \(SenseChooser.unavailableReason)")
            print("profile: \(MachineProfile.statusLine)")
            print("policy: " + ModelPolicy.current.lines.map { "\($0.name) \($0.value)" }.joined(separator: ", "))
            await status(entries: dict.entryCount, all: args.count > 2 && args[2] == "all")
        case "--menu", "--render-menu":
            try await menu(args)
        case "--lookup" where args.count >= 4:
            let dict = try CEDict.load()
            let passage = Array(args[2])
            let index: Int
            if let n = Int(args[3]) { index = n }
            else if let r = args[2].range(of: args[3]) { index = args[2].distance(from: args[2].startIndex, to: r.lowerBound) }
            else { print("word not in passage"); return }
            try await lookup(passage: passage, index: index, dict: dict)
        case "--snap" where args.count >= 3:
            // --snap 电商平【台大促时】，…: prints the selection widened to whole words.
            let dict = try CEDict.load()
            for raw in args[2...] {
                guard let a = raw.firstIndex(of: "【"), let b = raw.firstIndex(of: "】") else { print("mark the selection 【】"); continue }
                let lo = raw.distance(from: raw.startIndex, to: a), hi = raw.distance(from: raw.startIndex, to: b) - 1
                let passage = Array(raw.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: ""))
                // Marks in the wrong order, or ones whose removal merges characters (\r【\n】).
                guard lo < hi, hi <= passage.count else { print("bad selection marks"); continue }
                let r = Segmenter.wholeWords(lo..<hi, in: passage, dict: dict)
                print("\(String(passage[lo..<hi])) → \(String(passage[r]))")
            }
        case "--part-of" where args.count >= 3:
            // --part-of 修车已经【彻】底没戏了: the word a selected character belongs to, as its card shows it.
            let dict = try CEDict.load()
            for raw in args[2...] {
                guard let a = raw.firstIndex(of: "【") else { continue }
                let i = raw.distance(from: raw.startIndex, to: a)
                let passage = Array(raw.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: ""))
                guard i < passage.count else { print("bad selection marks"); continue }
                guard let r = Segmenter.enclosingWord(of: i..<(i + 1), in: passage, dict: dict) else { print("\(passage[i])\t—"); continue }
                let word = String(passage[r]), senses = dict.senses(for: word)
                let n = NoteCues.senseNumber(word, at: r, in: passage, senses: senses) ?? 1
                print("\(passage[i])\t\(word)\t\(Gloss.short(senses[n - 1].gloss))\t(\(senses.count) senses)")
            }
        case "--segment-file" where args.count >= 3:
            // One sentence per line: prints each line's phrase-card split, for comparing segmenter changes.
            // With `clicks`, the word a click on each character opens instead (the word card's path).
            let dict = try CEDict.load()
            let clicks = args.count >= 4 && args[3] == "clicks"
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") {
                let passage = Array(String(line))
                if clicks {
                    print(passage.indices.map { i in Segmenter.word(at: i, in: passage, dict: dict)?.word ?? String(passage[i]) }.joined(separator: " "))
                } else {
                    print(Segmenter.phrase(0..<passage.count, in: passage, dict: dict).map(\.text).joined(separator: " "))
                }
            }
        case "--eval-phrase" where args.count >= 3:
            // Word senses as a phrase card picks them, on labelled sentences.
            // --eval-phrase notes/phrase-eval.tsv [D|H]; uses the current sense picker.
            let dict = try CEDict.load()
            var right = 0, total = 0, unoffered = 0, unsplit = 0, calibration = Calibration()
            let started = Date()
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
                let f = line.split(separator: "\t").map(String.init)
                guard f.count == 4, args.count < 4 || f[0] == args[3] else { continue }
                let passage = Array(f[1]), wants = f[3].lowercased().split(separator: "|").map(String.init)
                let tokens = Segmenter.phrase(0..<passage.count, in: passage, dict: dict)
                total += 1
                guard let token = tokens.first(where: { $0.text == f[2] }) else {
                    unsplit += 1
                    print("SPLIT \(f[1]) [\(f[2])]: \(tokens.map(\.text).joined(separator: " "))")
                    continue
                }
                let senses = dict.senses(for: token.text)
                let matches = { (s: Sense) in wants.contains { s.gloss.lowercased().contains($0) } }
                if !senses.contains(where: matches) { unoffered += 1 }
                let translation = await LocalModel.isAvailable() ? nil : try? await Translator.translate(f[1])
                let picks = await PhraseState.resolve(tokens, in: passage, dict: dict, translation: translation)
                let n = senses.count == 1 ? 1 : (picks[token.id]?.senseNumber ?? 1)
                let got = senses[safe: n - 1]
                if senses.count > 1 { calibration.add(token.text, n, right: got.map(matches) ?? false) }
                if let got, matches(got) { right += 1 }
                else { print("WRONG \(f[1]) [\(f[2])] want \(f[3]), got: \(got?.gloss.prefix(60) ?? "none")\(senses.contains(where: matches) ? "" : "  (right sense not offered)")") }
            }
            calibration.report()
            print("right \(right)/\(total), right sense not offered \(unoffered), word split differently \(unsplit), \(Int(Date().timeIntervalSince(started))) s")
        case "--check-data":
            // Every override keyed to a dictionary sense still finds it: notes and examples by
            // word|pinyin|gloss, cues by gloss, sense-order lines by sense count. A dictionary
            // update that rewords a gloss would otherwise drop them silently. Exits 1 on any miss.
            let dict = try CEDict.load()
            var misses: [String] = []
            func has(_ key: String) -> Bool {
                let f = key.split(separator: "|", maxSplits: 2).map(String.init)
                return f.count == 3 && dict.senses(for: f[0], handOrdered: false).contains { $0.pinyin == f[1] && $0.gloss == f[2] }
            }
            for key in NotesStore.shared.keys where !has(key) { misses.append("note: \(key)") }
            for key in ExamplesStore.shared.keys where !has(key) { misses.append("examples: \(key)") }
            for (word, cues) in NoteCues.byWord {
                let glosses = Set(dict.senses(for: word, handOrdered: false).map(\.gloss))
                for c in cues where !glosses.contains(c.gloss) { misses.append("cue: \(word) \(c.cue) → \(c.gloss)") }
            }
            for (word, order) in SenseOrder.shared where dict.senses(for: word, handOrdered: false).count != order.count {
                misses.append("sense order: \(word) was written for \(order.count) senses, now \(dict.senses(for: word, handOrdered: false).count)")
            }
            for (word, order) in SenseOrder.everyday where dict.senses(for: word, handOrdered: false).count != order.count {
                misses.append("everyday sense: \(word) was written for \(order.count) senses, now \(dict.senses(for: word, handOrdered: false).count)")
            }
            // A character's vulgar sense is rare: listed last, never offered to the model (日 in 琴日 was
            // read "to fuck"). Words where it is the meaning (坑爹) and 肏, with nothing else, keep theirs.
            for word in ["日", "戳", "靠", "干", "幹"] {
                let senses = dict.senses(for: word)
                if !senses.filter({ CEDict.isVulgar($0.gloss) }).allSatisfy(\.rare) || senses.forModel.contains(where: { CEDict.isVulgar($0.gloss) })
                    || !senses.contains(where: { CEDict.isVulgar($0.gloss) }) {
                    misses.append("vulgar: \(word)'s vulgar sense isn't rare, or is offered to the model")
                }
            }
            if dict.senses(for: "坑爹").contains(where: \.rare) || dict.senses(for: "肏").forModel.isEmpty { misses.append("vulgar: 坑爹 or 肏 lost a sense") }
            // "see you tomorrow" is a meaning, not a pointer to another entry; the joke sense after it is rare.
            if dict.senses(for: "明天见").forModel.map(\.gloss) != ["see you tomorrow"] || !dict.senses(for: "再见").contains(where: { $0.gloss == "see you again later" }) {
                misses.append("see: 明天见 or 再见 lost \"see you …\" as a meaning")
            }
            // Usage notes: the lint, their readings and `only` parts, and the cases the cards rely on (--usage-check).
            misses += await MainActor.run { NotesBuilder.usageCheck(dict: dict) }
            print("notes \(NotesStore.shared.count), examples \(ExamplesStore.shared.count), cues \(NoteCues.byWord.values.map(\.count).reduce(0, +)), sense orders \(SenseOrder.shared.count), everyday senses \(SenseOrder.everyday.count), usage notes \(UsageNotes.shared.count): \(misses.count) unmatched")
            misses.forEach { print("  " + $0) }
            if !misses.isEmpty { exit(1) }
        case "--senses-all" where args.count >= 3:
            // Every sense of each word with its reading, before sense-order.tsv is applied
            // (LONGYAN_NO_SENSE_ORDER=1), for writing that file: --senses-all 眼 到 …
            let dict = try CEDict.load()
            for word in args.dropFirst(2) {
                let senses = dict.senses(for: word)
                print("\(word)\t\(senses.count)")
                for (i, s) in senses.enumerated() { print("  \(i + 1). [\(s.pinyin)] \(s.gloss)\(s.rare ? "  (rare)" : "")") }
            }
        case "--gloss-table" where args.count >= 3:
            // Every distinct definition in the dictionary text (and extra-words.u8 beside it), with
            // what the card makes of it: readable, short, listed and the part of speech, tab
            // separated. A reference for checking a change to Gloss or PartOfSpeech touches nothing else.
            let url = URL(fileURLWithPath: args[2])
            var seen = Set<String>(), lines: [String] = []
            for file in [url, url.deletingLastPathComponent().appendingPathComponent("extra-words.u8")] {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                text.enumerateLines { line, _ in
                    guard let e = CEDict.parse(line) else { return }
                    for d in e.definitions where seen.insert(d).inserted { lines.append(d) }
                }
            }
            for d in lines {
                print([d, Gloss.readable(d), Gloss.short(d), Gloss.listed(d), PartOfSpeech.guess(d)?.rawValue ?? "-"].joined(separator: "\t"))
            }
        case "--senses" where args.count >= 3:
            // A word's senses as the model sees them, numbered: --senses 等 [more words…]
            let dict = try CEDict.load()
            for word in args.dropFirst(2) {
                let senses = dict.senses(for: word).forModel
                print(word + "\t" + senses.enumerated().map { "\($0 + 1). \($1.gloss)" }.joined(separator: " | "))
            }
        case "--teach" where args.count >= 3:
            // EXPERIMENT: passages with the selection in 【】, one per line → selection, the context
            // the app sends, and the translation, tab separated (training data for a smaller model).
            let dict = try CEDict.load()
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") {
                let s = String(line), raw = s.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: "")
                let passage = Array(raw)
                guard let a = s.firstIndex(of: "【"), let b = s.firstIndex(of: "】") else { continue }
                let lo0 = s.distance(from: s.startIndex, to: a), hi0 = s.distance(from: s.startIndex, to: b) - 1
                let r = Segmenter.wholeWords(lo0..<hi0, in: passage, dict: dict)
                let selected = String(passage[r]), context = Segmenter.translationContext(for: r, in: passage)
                let t = (try? await LocalModel.translate(selected, context: context, dict: dict)) ?? ""
                print("\(selected)\t\(context ?? "")\t\(t.replacingOccurrences(of: "\n", with: " "))")
                fflush(stdout)
            }
        case "--hints" where args.count >= 3:
            // EXPERIMENT: passages with the selection in 【】, one per line → the selection the app sends and
            // IdiomHints for it ("word=gloss" joined by " ;; "), tab separated, for other translators' runners.
            let dict = try CEDict.load()
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") {
                let s = String(line), passage = Array(s.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: ""))
                guard let a = s.firstIndex(of: "【"), let b = s.firstIndex(of: "】") else { print(""); continue }
                let lo0 = s.distance(from: s.startIndex, to: a), hi0 = s.distance(from: s.startIndex, to: b) - 1
                let r = Segmenter.wholeWords(lo0..<hi0, in: passage, dict: dict)
                print("\(String(passage[r]))\t" + IdiomHints.hints(for: String(passage[r]), dict: dict).map { "\($0.0)=\($0.1)" }.joined(separator: " ;; "))
            }
        case "--card-rows" where args.count >= 3:
            // EXPERIMENT: passages with the selection in 【】, one per line → every phrase-card row, tab separated:
            // line number (0-based), word, grammar summary or -, the word's senses numbered (n. gloss | ...), the
            // current model's pick (sense number or -), the everyday sense shown with no model. Picks run as the card runs them, after the translation.
            let dict = try CEDict.load()
            for (n, line) in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let s = String(line), raw = s.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: "")
                let passage = Array(raw)
                guard let a = s.firstIndex(of: "【"), let b = s.firstIndex(of: "】") else { continue }
                let lo0 = s.distance(from: s.startIndex, to: a), hi0 = s.distance(from: s.startIndex, to: b) - 1
                let r = Segmenter.wholeWords(lo0..<hi0, in: passage, dict: dict)
                let selected = String(passage[r]), context = Segmenter.translationContext(for: r, in: passage)
                if selected.count == 1 || !dict.senses(for: selected).isEmpty { continue }   // a word card, not a phrase card
                let tokens = Segmenter.phrase(r, in: passage, dict: dict)
                let translation = try? await LocalModel.translate(selected, context: context, dict: dict)
                let picks = await PhraseState.resolve(tokens, in: passage, dict: dict, translation: translation)
                for t in tokens {
                    let senses = dict.senses(for: t.text)
                    let grammar = GrammarWords.entry(t.text, in: passage, at: t.range.lowerBound)?.summary ?? "-"
                    let list = senses.enumerated().map { "\($0 + 1). \($1.gloss.prefix(90))" }.joined(separator: " | ")
                    print("\(n)\t\(t.text)\t\(grammar.replacingOccurrences(of: "\t", with: " "))\t\(list.replacingOccurrences(of: "\t", with: " "))\t\(picks[t.id].map { String($0.senseNumber) } ?? "-")\t\(dict.everydayIndex(for: t.text, in: senses) + 1)")
                }
                fflush(stdout)
            }
        case "--eval-real" where args.count >= 3:
            // Lookups from real reading: --eval-real notes/real-eval.tsv [P|S|T] [nocontext]
            //   P  passage with the selection in 【】, a word in it, wanted senses: the phrase card's pick
            //   S  sentence, a word in it, wanted senses: the single-word card's pick
            //   T  passage with the selection in 【】, phrases the translation must contain | …,
            //      and optionally ones it must not; `nocontext` translates the selection alone
            // Wanted senses are substrings of the dictionary sense, | separated.
            let dict = try CEDict.load()
            let only = args.count >= 4 && args[3].count == 1 ? args[3] : nil
            let withContext = !args.contains("nocontext")
            var right: [String: Int] = [:], total: [String: Int] = [:], unoffered = 0
            var ms: [String: Int] = [:], calibration = Calibration()
            var substringRight = 0   // T right under the old substring matching, for comparison
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 4, only == nil || f[0] == only else { continue }
                let kind = f[0]
                // The selection is what's between 【】; without them, the whole text.
                let raw = f[1].replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: "")
                let passage = Array(raw)
                let markedLo = f[1].firstIndex(of: "【").map { f[1].distance(from: f[1].startIndex, to: $0) } ?? 0
                let markedHi = f[1].firstIndex(of: "】").map { f[1].distance(from: f[1].startIndex, to: $0) - 1 } ?? passage.count
                // Widened to whole words, as the app does (LONGYAN_NO_SNAP=1 keeps the selection as marked).
                let snapped = ProcessInfo.processInfo.environment["LONGYAN_NO_SNAP"] == nil
                    ? Segmenter.wholeWords(markedLo..<markedHi, in: passage, dict: dict) : markedLo..<markedHi
                let lo = snapped.lowerBound, hi = snapped.upperBound
                let started = Date()
                total[kind, default: 0] += 1
                defer { ms[kind, default: 0] += Int(Date().timeIntervalSince(started) * 1000) }
                if kind == "T" {
                    let selected = String(passage[lo..<hi])
                    let context = withContext ? Segmenter.translationContext(for: lo..<hi, in: passage) : nil
                    let t = (try? await LocalModel.translate(selected, context: context, dict: dict)) ?? ""
                    let lower = t.lowercased()
                    let must = f[3].lowercased().split(separator: "|").map(String.init)
                    let mustNot = f.count > 4 ? f[4].lowercased().split(separator: "|").map(String.init) : []
                    let ok = (must.isEmpty || must.contains { containsPhrase($0, in: lower) }) && !mustNot.contains { containsPhrase($0, in: lower) }
                    if (must.isEmpty || must.contains { lower.contains($0) }) && !mustNot.contains { lower.contains($0) } { substringRight += 1 }
                    if ok { right[kind, default: 0] += 1 } else { print("WRONG T [\(selected)] want \(f[3])\(mustNot.isEmpty ? "" : ", not " + f[4]): \(t)") }
                    continue
                }
                let wants = f[3].lowercased().split(separator: "|").map(String.init)
                let matches = { (s: Sense) in wants.contains { s.gloss.lowercased().contains($0) } }
                var senses: [Sense] = [], n = 1, word = f[2]
                if kind == "P" {
                    let tokens = Segmenter.phrase(lo..<hi, in: passage, dict: dict)
                    guard let token = tokens.first(where: { $0.text == f[2] }) else {
                        print("SPLIT P [\(f[2])]: \(tokens.map(\.text).joined(separator: " "))"); continue
                    }
                    senses = dict.senses(for: token.text)
                    let picks = await PhraseState.resolve(tokens, in: passage, dict: dict)
                    n = senses.count == 1 ? 1 : (picks[token.id]?.senseNumber ?? 1)
                } else {
                    guard let at = raw.range(of: f[2]).map({ raw.distance(from: raw.startIndex, to: $0.lowerBound) }),
                          let ctx = Segmenter.word(at: at, in: passage, dict: dict) else { continue }
                    word = ctx.word
                    senses = dict.senses(for: ctx.word)
                    n = senses.count == 1 ? 1 : ((try? await SenseChooser.choose(for: ctx, senses: senses))?.senseNumber ?? 1)
                }
                if !senses.contains(where: matches) { unoffered += 1 }
                let got = senses[safe: n - 1]
                if senses.count > 1 { calibration.add(word, n, right: word == f[2] && (got.map(matches) ?? false)) }
                if word == f[2], let got, matches(got) { right[kind, default: 0] += 1 }
                else { print("WRONG \(kind) [\(word)] want \(f[3]), got: \(got?.gloss.prefix(60) ?? "none")\(senses.contains(where: matches) ? "" : "  (right sense not offered)")  …\(String(passage[max(0, lo - 12)..<min(passage.count, hi + 6)]))") }
            }
            calibration.report()
            for k in total.keys.sorted() {
                print("\(k): right \(right[k, default: 0])/\(total[k]!), \(ms[k, default: 0] / max(total[k]!, 1)) ms each")
            }
            if total["T"] != nil { print("T with substring matching: right \(substringRight)") }
            if unoffered > 0 { print("right sense not offered: \(unoffered)") }
        case "--eval-single" where args.count >= 3:
            // The same file as --eval-phrase, picked the way a single-word card does.
            let dict = try CEDict.load()
            var right = 0, total = 0, unoffered = 0, calibration = Calibration()
            let started = Date()
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
                let f = line.split(separator: "\t").map(String.init)
                guard f.count == 4, args.count < 4 || f[0] == args[3] else { continue }
                let passage = Array(f[1]), wants = f[3].lowercased().split(separator: "|").map(String.init)
                guard let at = f[1].range(of: f[2]).map({ f[1].distance(from: f[1].startIndex, to: $0.lowerBound) }),
                      let ctx = Segmenter.word(at: at, in: passage, dict: dict) else { continue }
                total += 1
                let senses = dict.senses(for: ctx.word)
                let matches = { (s: Sense) in wants.contains { s.gloss.lowercased().contains($0) } }
                if !senses.contains(where: matches) { unoffered += 1 }
                let n = (try? await SenseChooser.choose(for: ctx, senses: senses))?.senseNumber ?? 1
                let got = senses[safe: n - 1]
                if senses.count > 1 { calibration.add(ctx.word, n, right: ctx.word == f[2] && (got.map(matches) ?? false)) }
                if ctx.word == f[2], let got, matches(got) { right += 1 }
                else { print("WRONG \(f[1]) [\(ctx.word)] want \(f[3]), got: \(got?.gloss.prefix(60) ?? "none")\(senses.contains(where: matches) ? "" : "  (right sense not offered)")") }
            }
            calibration.report()
            print("right \(right)/\(total), right sense not offered \(unoffered), \(Int(Date().timeIntervalSince(started))) s")
        case "--gloss-audit" where args.count >= 3:
            // Every sense of every word in a file of sentences, with the short meaning a card
            // would show; flags the ones that still read like a dictionary. --gloss-audit f [all]
            let dict = try CEDict.load()
            var seen: Set<String> = []
            for line in try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") {
                let passage = Array(String(line))
                for t in Segmenter.phrase(0..<passage.count, in: passage, dict: dict) {
                    for sense in dict.senses(for: t.text) where seen.insert(t.text + sense.gloss).inserted {
                        let short = Gloss.short(sense.gloss), lower = short.lowercased()
                        let flagged = short.count > 32 || short.contains(where: isCJK)
                            || ["particle", "classifier", "marker", "used ", "variant", "suffix", "prefix", "structural", "modal", "(", "\""].contains { lower.contains($0) }
                        if flagged || args.count >= 4 { print("\(t.text)\t\(short)\t<<\(sense.gloss)>>") }
                    }
                }
            }
        case "--phrase" where args.count >= 3:
            let dict = try CEDict.load()
            let raw = Array(args[2])
            let selection = Selection(passage: raw, range: 0..<raw.count, bounds: nil, source: .focused, appName: nil).trimmed()
            let passage = selection.passage, text = selection.text
            let tokens = Segmenter.phrase(selection.range, in: passage, dict: dict)
            // The phrase card's pipeline: translation first, then every word's sense, streamed.
            let t = Date()
            let local = await LocalModel.isAvailable()
            let translation = local ? try await LocalModel.translate(text) : try await Translator.translate(text)
            let apple = ProcessInfo.processInfo.environment["LONGYAN_COMPARE_APPLE"] == "1" ? try? await Translator.translate(text) : nil
            print("translation: \(translation)  [\(local ? "local" : "Apple"), \(Int(Date().timeIntervalSince(t) * 1000)) ms]")
            if let apple { print("Apple:       \(apple)") }
            let r = Date()
            var firstPick: Int?
            let picks = await PhraseState.resolve(tokens, in: passage, dict: dict) { _, _ in
                if firstPick == nil { firstPick = Int(Date().timeIntervalSince(r) * 1000) }
            }
            // Exactly what each row of the card shows.
            for t in tokens {
                let list = dict.senses(for: t.text)
                let shown = picks[t.id].map { [list[$0.senseNumber - 1]] } ?? list
                let grammar = GrammarWords.entry(t.text, in: passage, at: t.range.lowerBound)
                print("  \(t.text)\t\(grammar?.summary ?? shortGloss(shown))")
            }
            print("senses: first in \(firstPick ?? 0) ms, all \(picks.count) in \(Int(Date().timeIntervalSince(r) * 1000)) ms: " + tokens.map { t in
                picks[t.id].map { "\(t.text)=\(headlineGloss(dict.senses(for: t.text)[$0.senseNumber - 1]))" } ?? t.text
            }.joined(separator: " / "))
        case "--site-json" where args.count >= 3:
            try await siteJSON(args[2])
        case "--site-words" where args.count >= 3:
            try await siteJSON(args[2], everySelection: false)
        case "--parts" where args.count >= 3:
            // --parts "<sentence>": the translation of every run of two or more of its words,
            // read in the sentence, as a phrase card gets it (to check none adds words).
            let dict = try CEDict.load()
            let passage = Array(args[2])
            _ = await LocalModel.isAvailable()
            let words = Segmenter.phrase(0..<passage.count, in: passage, dict: dict).filter { $0.text.contains(where: isCJK) }
            for i in words.indices {
                for j in words.indices where j > i {
                    let r = words[i].range.lowerBound..<words[j].range.upperBound
                    let t = try await LocalModel.translate(String(passage[r]), context: Segmenter.translationContext(for: r, in: passage), dict: dict)
                    print("\(String(passage[r]))\t\(t)")
                }
            }
        case "--render-phrase" where args.count >= 4:
            try await renderPhrase(args[2], expand: args.count >= 5 ? args[4] : nil, to: URL(fileURLWithPath: args[3]))
        case "--pdf-context" where args.count >= 5:
            // --pdf-context file.pdf <page index> "<selected text>"
            guard let doc = PDFDocument(url: URL(fileURLWithPath: args[2])), let i = Int(args[3]),
                  let raw = doc.page(at: i)?.string else { print("can't read page"); return }
            let text = Array(Passages.joinLines(raw))
            guard let r = Passages.find(args[4], in: text) else { print("selection not found"); return }
            let lo = max(0, r.lowerBound - 40), hi = min(text.count, r.upperBound + 40)
            print("found at \(r): …" + String(text[lo..<r.lowerBound]) + "【" + String(text[r]) + "】" + String(text[r.upperBound..<hi]) + "…")
        case "--render-onboarding" where args.count >= 4:
            // --render-onboarding <access|checking|offer|nospace|downloading|verifying|failed|done|ollama|file> out.png
            // and the window's later uses: running (opened again; with LONGYAN_STATUS=<state>, in that
            // state), running-noaccess, noaccess (a selection got no eye)
            try await renderOnboarding(args[2], to: URL(fileURLWithPath: args[3]))
        case "--render-tone-colors" where args.count >= 3:
            try await writePNG(ToneColorsView().background(Color(nsColor: .windowBackgroundColor)), to: URL(fileURLWithPath: args[2]))
        case "--render-chip" where args.count >= 3:
            try await writePNG(ChipButtonView {}.frame(width: 30, height: 30), to: URL(fileURLWithPath: args[2]))
        case "--render" where args.count >= 5:
            try await render(passage: args[2], click: args[3], to: URL(fileURLWithPath: args[4]))
        case "--notes-select" where args.count >= 4:
            let words = try NotesBuilder.select(frequencyFile: URL(fileURLWithPath: args[2]), dict: try CEDict.load(),
                                                count: args.count >= 5 ? Int(args[4]) ?? 500 : 500)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try enc.encode(words).write(to: URL(fileURLWithPath: args[3]))
            let senses = words.map(\.senses.count).reduce(0, +)
            print("selected \(words.count) words (\(words.filter { $0.kind == "idiom" }.count) idioms), \(senses) senses")
            print("sample: " + words.prefix(40).map(\.word).joined(separator: " "))
        case "--notes-from-list" where args.count >= 4:
            let (words, missing) = NotesBuilder.fromList(try String(contentsOfFile: args[2], encoding: .utf8), dict: try CEDict.load())
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try enc.encode(words).write(to: URL(fileURLWithPath: args[3]))
            print("\(words.count) words (\(words.filter { $0.kind == "idiom" }.count) idioms), \(words.map(\.senses.count).reduce(0, +)) senses")
            if !missing.isEmpty { print("not in dictionary: " + missing.joined(separator: " ")) }
        case "--notes-review" where args.count >= 6:
            // --notes-review selection.json annotations.tsv notes.json review.md
            let words = try JSONDecoder().decode([NotesBuilder.PilotWord].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
            var report = NotesBuilder.fromTSV(try String(contentsOfFile: args[3], encoding: .utf8), words: words)
            let written = report.notes.count
            if args.count >= 7 {
                NotesBuilder.applyCovers(try String(contentsOfFile: args[6], encoding: .utf8), to: &report, words: words)
                print("covers: \(report.notes.count - written) paraphrase senses share an existing note")
            }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
            try enc.encode(report.notes.filter { $0.problems.isEmpty }).write(to: URL(fileURLWithPath: args[4]))
            try NotesBuilder.review(report, words: words).write(to: URL(fileURLWithPath: args[5]), atomically: true, encoding: .utf8)
            print("notes \(report.notes.count), flagged \(report.notes.filter { !$0.problems.isEmpty }.count), unmatched \(report.errored.count)")
            for e in report.errored { print("  " + e) }
            for n in report.notes where !n.problems.isEmpty { print("  flagged \(n.word) \(n.problems): \(n.note)") }
        case "--examples-build" where args.count >= 5:
            // --examples-build selection.json examples.tsv Resources/examples.json
            let words = try JSONDecoder().decode([NotesBuilder.PilotWord].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
            let byWord = Dictionary(words.map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
            var map: [String: [String]] = [:]
            var unmatched: [String] = []
            let evalText = (try? String(contentsOfFile: "notes/phrase-eval.tsv", encoding: .utf8)) ?? ""
            for line in try String(contentsOfFile: args[3], encoding: .utf8).split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
                let cols = line.split(separator: "\t", maxSplits: 2).map(String.init)
                guard cols.count == 3, let w = byWord[cols[0]], let i = Int(cols[1]),
                      let sense = w.senses.first(where: { $0.index == i }) else { unmatched.append(String(line.prefix(30))); continue }
                map[NotesStore.key(w.word, sense.pinyin, sense.gloss), default: []].append(cols[2])
                if !cols[2].contains(w.word) { unmatched.append("doesn't use the word: \(cols[2])") }
                if evalText.contains(cols[2]) { unmatched.append("reuses an eval sentence: \(cols[2])") }
            }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
            try enc.encode(map).write(to: URL(fileURLWithPath: args[4]))
            print("\(map.values.map(\.count).reduce(0, +)) examples for \(map.count) senses; unmatched \(unmatched.count)")
            unmatched.forEach { print("  " + $0) }
        case "--notes-next" where args.count >= 4:
            // --notes-next <batch dir> <count>: starts a batch of the most looked-up unjudged words.
            let dict = try CEDict.load()
            let dir = URL(fileURLWithPath: args[2]), count = Int(args[3]) ?? 60
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var words: [NotesBuilder.PilotWord] = [], names: [String] = [], skipped: [String] = []
            var context: [String: String] = [:]
            for candidate in try NotesBuilder.nextCandidates() where words.count < count {
                let found = NotesBuilder.fromList(candidate.word, dict: dict).words
                // Place names and the like have nothing to judge. They're recorded with a
                // no-sense entry so that they don't come back in the next batch.
                if found.isEmpty { skipped.append(candidate.word); continue }
                words += found
                names.append(candidate.word)
                context[candidate.word] = candidate.sentence
            }
            let skippedWords = skipped.map { NotesBuilder.PilotWord(word: $0, rank: 0, kind: "skipped", senses: []) }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try enc.encode(words + skippedWords).write(to: dir.appendingPathComponent("selection.json"))
            try ("# Next words not yet judged: lookups first, then by frequency.\n" + names.joined(separator: " ") + "\n")
                .write(to: dir.appendingPathComponent("words.txt"), atomically: true, encoding: .utf8)
            let headers = ["annotations.tsv": "# word\tsense\ttag (L = lost in translation, C = cultural context)\tnote\n",
                           "note-covers.tsv": "# word\tnoted sense\tother senses that mean the same thing (the note shows for them too)\n",
                           "examples.tsv": "# word\tsense number (as in selection.json)\texample sentence. Never reuse eval sentences here.\n"]
            for (name, header) in headers where !FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) {
                try header.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            for w in words {
                print(w.word + " | " + w.senses.map { "\($0.index)[\($0.pinyin)] \($0.gloss.prefix(60))" }.joined(separator: " / "))
                if let s = context[w.word], !s.isEmpty { print("    seen in: " + s) }
            }
            print("\(words.count) words, \(words.map(\.senses.count).reduce(0, +)) senses; skipped: \(skipped.joined(separator: " "))")
        case "--notes-progress":
            let judged = try NotesBuilder.judgedWords().filter { $0.kind != "skipped" }
            let notes = try JSONDecoder().decode([NotesBuilder.Note].self, from: Data(contentsOf: URL(fileURLWithPath: "Resources/notes.json")))
            print("\(judged.count) words judged, target 5000; \(Set(notes.map(\.word)).count) words have notes (\(notes.count) notes); \(try NotesBuilder.unjudgedLookups().count) looked-up words waiting")
        case "--usage-check":
            // --usage-check: the usage notes (Resources/usage-notes.json) against the lint, the
            // dictionary and the cases the cards rely on. Also part of --check-data. Exits 1 on a problem.
            let dict = try CEDict.load()
            let problems = await MainActor.run { NotesBuilder.usageCheck(dict: dict) }
            for n in UsageNotes.shared.sorted(by: { $0.word < $1.word }) {
                let senses = dict.senses(for: n.word)
                let on = senses.indices.filter { n.fits(senses[$0]) }.map { String($0 + 1) }.joined(separator: " ")
                print("\(n.word) \(n.pinyin)\(n.only.map { " only " + $0.joined(separator: " / ") } ?? "") (\(n.note.count) characters): on senses \(on) of \(senses.count)")
                for i in senses.indices where n.fits(senses[i]) { print("    \(i + 1). [\(senses[i].pinyin)] \(senses[i].gloss)") }
            }
            print("usage notes \(UsageNotes.shared.count): \(problems.count) problems")
            problems.forEach { print("  " + $0) }
            if !problems.isEmpty { exit(1) }
        case "--notes-lint":
            // --notes-lint [notes.json]: the style checks on every distinct note, with counts.
            let url = URL(fileURLWithPath: args.count >= 3 ? args[2] : "Resources/notes.json")
            let notes = try JSONDecoder().decode([NotesBuilder.Note].self, from: Data(contentsOf: url))
            var seen = Set<String>(), counts: [String: Int] = [:], flagged = 0
            for n in notes where seen.insert(n.note).inserted {
                let found = NotesBuilder.problems(in: n.note)
                if !found.isEmpty { flagged += 1 }
                for p in found { counts[p.hasPrefix("long") ? "long" : p, default: 0] += 1 }
                if args.contains("--list"), !found.isEmpty { print("\(n.word)\t\(found.joined(separator: ", "))\t\(n.note)") }
            }
            print("\(seen.count) distinct notes, \(flagged) flagged")
            for (p, c) in counts.sorted(by: { $0.value > $1.value }) { print("  \(c)\t\(p)") }
        case "--notes-merge" where args.count >= 4:
            // --notes-merge batch-notes.json batch-examples.json: adds a batch to Resources/. A sense
            // that's already there keeps its place and takes the batch's text.
            let notesURL = URL(fileURLWithPath: "Resources/notes.json"), examplesURL = URL(fileURLWithPath: "Resources/examples.json")
            func key(_ n: NotesBuilder.Note) -> String { NotesStore.key(n.word, n.pinyin, n.gloss) }
            var notes = try JSONDecoder().decode([NotesBuilder.Note].self, from: Data(contentsOf: notesURL))
            for note in try JSONDecoder().decode([NotesBuilder.Note].self, from: Data(contentsOf: URL(fileURLWithPath: args[2]))) {
                if let i = notes.firstIndex(where: { key($0) == key(note) }) { notes[i] = note } else { notes.append(note) }
            }
            var examples = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: examplesURL))
            examples.merge(try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))) { _, new in new }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
            try enc.encode(notes).write(to: notesURL)
            try enc.encode(examples).write(to: examplesURL)
            print("now \(notes.count) notes across \(Set(notes.map(\.word)).count) words, examples for \(examples.count) senses")
        case "--notes-submit" where args.count >= 4:
            let words = try JSONDecoder().decode([NotesBuilder.PilotWord].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
            let batch = try await NotesBuilder.submit(words)
            try JSONSerialization.data(withJSONObject: batch, options: .prettyPrinted).write(to: URL(fileURLWithPath: args[3]))
            print("batch \(batch["id"] ?? "?"): \(batch["processing_status"] ?? "?"), \(words.count) requests")
        case "--notes-status" where args.count >= 3:
            let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[2]))) as? [String: Any] ?? [:]
            let batch = try await NotesBuilder.status(id: saved["id"] as? String ?? "")
            print("\(batch["processing_status"] ?? "?") \(batch["request_counts"] ?? "")")
        case "--notes-fetch" where args.count >= 6:
            let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[2]))) as? [String: Any] ?? [:]
            let words = try JSONDecoder().decode([NotesBuilder.PilotWord].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
            let report = try await NotesBuilder.fetch(id: saved["id"] as? String ?? "", words: words)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try enc.encode(report.notes).write(to: URL(fileURLWithPath: args[4]))
            try NotesBuilder.review(report, words: words).write(to: URL(fileURLWithPath: args[5]), atomically: true, encoding: .utf8)
            print("notes \(report.notes.count), flagged \(report.notes.filter { !$0.problems.isEmpty }.count), failed \(report.errored.count)")
        case "--history-export" where args.count >= 4:
            // --history-export anki|csv OUT: the History window's export of the whole history.
            let entries = HistoryReader.entries(dict: try CEDict.load())
            let text = args[2] == "anki" ? HistoryExport.anki(entries) : HistoryExport.csv(entries)
            try text.write(toFile: args[3], atomically: true, encoding: .utf8)
            print("\(entries.count) lookups, \(HistoryExport.unique(entries).count) rows to \(args[3])")
        case "--compile-dict" where args.count >= 3:
            // --compile-dict OUT: the text dictionary as the app's compiled file, checked word by word.
            let dict = try CEDict.load()
            print("compiled \(try dict.compile(to: URL(fileURLWithPath: args[2]))) headwords to \(args[2])")
        case "--eval-notes":
            try await evalNotes(dict: try CEDict.load())
        case "--edge" where args.count >= 3:
            // --edge FILE [ms]: the selection path on a file of inputs (EdgeHarness.swift).
            try await EdgeHarness.run(args[2], timings: args.count >= 4 && args[3] == "ms")
        case "--eval":
            try await eval(dict: try CEDict.load())
        case "--card-work" where args.count >= 3:
            // --card-work FILE: a script of eyes and clicks against CardWork, counting the model's requests.
            try await CardWorkCheck.run(args[2])
        case "--bench" where args.count >= 3:
            // --bench FILE: runs a file of lookups and counts each model request (Bench.swift).
            try await Bench.run(args)
        case "--bench-cancel" where args.count >= 3:
            // --bench-cancel FILE [ms]: every second item is cancelled mid-read first, then run.
            try await Bench.cancel(args)
        case "--bench-reload" where args.count >= 4:
            // --bench-reload N FILE: the first card after the model, or its saved states, were let go.
            try await Bench.reload(args)
        case "--trace-check":
            // The trace's test: its line can't hold text, and real Chinese lookups write none.
            // Writes only to a temporary folder, and never asks the model.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("longyan-trace-check-\(getpid())", isDirectory: true)
            let result = await TraceCheck.run(dict: try CEDict.load(), in: folder)
            try? FileManager.default.removeItem(at: folder)
            print(result.report.joined(separator: "\n"))
            print(result.failures == 0 ? "trace check: passed" : "trace check: \(result.failures) FAILED")
            if result.failures > 0 { exit(1) }
        case "--normalize-check":
            // The normaliser's test: fixed cases and the range property (TextNormalizerCheck.swift).
            let result = TextNormalizerCheck.run(timed: true, readings: try CEDict.load().readings(of:))
            print(result.report.joined(separator: "\n"))
            print(result.failures == 0 ? "normalize check: passed" : "normalize check: \(result.failures) FAILED")
            if result.failures > 0 { exit(1) }
        case "--clean-file" where args.count >= 3:
            // --clean-file FILE…: the normaliser on every line of the files, each line read as a
            // whole selection. Prints how many lines each rule changed and those lines; then
            // what language each line is called, as a whole and at each of its Chinese
            // characters pointed at, with the lines not called Mandarin.
            let names: [(Cleaned, String)] = [(.invisible, "invisible"), (.unwrapped, "unwrapped"), (.spaced, "spaced"), (.ruby, "ruby"), (.citation, "citation")]
            var lines = 0, counts: [String: Int] = [:], kinds: [TextKind: Int] = [:], points = 0, pointKinds: [TextKind: Int] = [:], titled = 0
            let dict = try CEDict.load()
            for file in args.dropFirst(2) {
                for line in try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n") {
                    let passage = Array(String(line))
                    let t = TextNormalizer.normalize(passage, range: 0..<passage.count, origin: .focused, readings: dict.readings(of:))
                    lines += 1
                    let fired = names.filter { t.cleaned.contains($0.0) }.map(\.1)
                    for name in fired { counts[name, default: 0] += 1 }
                    if !fired.isEmpty { print("\(fired.joined(separator: ","))\t\(String(line).debugDescription)\t\(String(t.passage).debugDescription)") }
                    kinds[t.kind, default: 0] += 1
                    if t.inTitleMarks { titled += 1 }
                    var here: Set<TextKind> = []
                    for i in passage.indices where isCJK(passage[i]) {
                        let k = TextNormalizer.normalize(passage, range: i..<i, origin: .pointer).kind
                        points += 1
                        pointKinds[k, default: 0] += 1
                        here.insert(k)
                    }
                    if t.kind != .mandarin || !here.subtracting([.mandarin]).isEmpty {
                        print("\(t.kind.rawValue)\tpointed: \(here.map(\.rawValue).sorted().joined(separator: ","))\t\(String(line).debugDescription)")
                    }
                }
            }
            let order: [TextKind] = [.mandarin, .japanese, .cantonese, .mixed, .noChinese]
            print("\(lines) lines: " + names.map { "\($0.1) \(counts[$0.1] ?? 0)" }.joined(separator: ", "))
            print("\(lines) lines as selections: " + order.map { "\($0.rawValue) \(kinds[$0] ?? 0)" }.joined(separator: ", ") + "; in title marks \(titled)")
            print("\(points) characters pointed at: " + order.map { "\($0.rawValue) \(pointKinds[$0] ?? 0)" }.joined(separator: ", "))
        case "--read-app" where args.count >= 3:
            // --read-app <bundle id> [eye|hotkey] [x,y] [--show-text]: the real reader on a
            // running app's selection, then the plan; lengths only unless --show-text (ReadApp.swift).
            try await ReadApp.run(args)
        case "--read-check":
            // The readers' test: reads this process's own off-screen window (ReadCheck.swift).
            print(await ReadCheck.run())
        case "--trace-summary":
            // --trace-summary [FOLDER]: the trace as totals (by app and source, the word-only
            // share, the eye). Reads the two files and prints; nothing is sent or changed.
            let folder = await MainActor.run { Trace.override ?? TraceFolder.url }
            print(TraceSummary.text(in: args.count >= 3 ? URL(fileURLWithPath: args[2], isDirectory: true) : folder))
        default:
            print("usage: LongyanReader --status | --lookup \"<passage>\" <word|index> | --phrase \"<text>\" | --eval | --render … | --render-phrase …")
        }
    }

    private static func lookup(passage: [Character], index: Int, dict: CEDict) async throws {
        guard let ctx = Segmenter.word(at: index, in: passage, dict: dict) else { print("no Chinese word at index \(index)"); return }
        let senses = dict.senses(for: ctx.word)
        print("word: \(ctx.word)  alternatives: \(ctx.alternatives)")
        print("sentence: \(ctx.sentence)")
        for (i, s) in senses.enumerated() { print("  \(i + 1). [\(Pinyin.marked(s.pinyin))] \(s.gloss)") }
        _ = await LocalModel.isAvailable()
        guard SenseChooser.canChoose, !senses.isEmpty else { print("sense chooser: \(SenseChooser.noPickerReason)"); return }
        let t = Date()
        let c = try await SenseChooser.choose(for: ctx, senses: senses)
        print("chosen: \(c.senseNumber). \(senses[c.senseNumber - 1].gloss)  [\(Int(Date().timeIntervalSince(t) * 1000)) ms]")
        print("meaning here: \(c.meaningHere)")
        print("tag: \(c.tag.rawValue)\(c.note.isEmpty ? "" : "\nnote: \(c.note)")")
    }

    /// Hand-labelled cases: (passage, clicked text, expected word, expected sense substring, tag that should appear or nil).
    static let cases: [(String, String, String, String, NuanceTag?)] = [
        ("我们研究生命的起源。", "生", "生命", "life", nil),
        ("他是研究生。", "生", "研究生", "graduate student", nil),
        ("这个办法行不行？", "行", "行", "OK", nil),
        ("他在银行工作。", "行", "银行", "bank", nil),
        ("我已经吃了饭了。", "了", "了", "completed action", nil),
        ("他长得很高。", "长", "长得", "to look", nil),
        ("这条路很长。", "长", "长", "long", nil),
        ("他是我们的校长。", "长", "校长", "head", nil),
        ("他靠关系找到了工作。", "关系", "关系", "connection", .culturalContext),
        ("他们掠夺了村庄的粮食。", "掠夺", "掠夺", "plunder", nil),
        ("明朝实行海禁，闭关锁国。", "闭关锁国", "闭关锁国", "close", .culturalContext),
        ("有识之士都应该站出来说话。", "识", "有识之士", "knowledge", nil),
        ("他打了一个电话。", "打", "打", "", nil),
        ("这本书很有意思。", "意思", "有意思", "interesting", nil),
        ("你这是什么意思？", "意思", "意思", "meaning", nil),
        ("春节的时候大家都回家过年。", "过年", "过年", "New Year", .culturalContext),
        // Senses that carry a prewritten note: the note only shows if the right sense is chosen.
        ("他靠关系找到了工作。", "关系", "关系", "guanxi", .culturalContext),
        ("这是一点小意思，请收下。", "意思", "小意思", "token", nil),
        ("他给医生塞了一个红包。", "红包", "红包", "bribe", .culturalContext),
        ("奶奶上个月走了，全家人都很难过。", "走", "走", "to die", .lostInTranslation),
        ("我这个人比较佛系，不想跟别人争。", "佛系", "佛系", "chill", .lostInTranslation),
        ("这条新闻太离谱了。", "离谱", "离谱", "inappropriate", .lostInTranslation),
        ("他上班的时候经常摸鱼。", "摸鱼", "摸鱼", "loaf", .lostInTranslation),
        // The noted sense is wrong here: the tie-break must not switch to it.
        ("时间不早了，我们走吧。", "走", "走", "to go", nil),
        ("他每天走路去学校。", "走", "走路", "to walk", nil),
        ("这件事跟你没关系。", "关系", "没关系", "doesn't matter", nil),
        ("我们周末去河边摸鱼。", "摸鱼", "摸鱼", "catch fish", nil),
        ("这个人很老实，从来不说谎。", "老实", "老实", "honest", nil),
        ("他太老实了，总是被人骗。", "老实", "老实", "gullible", .lostInTranslation),
    ]

    static func eval(dict: CEDict) async throws {
        var wordOK = 0, senseOK = 0, failures = 0, totalMs = 0
        for (passage, click, wantWord, wantSense, _) in cases {
            let index = passage.distance(from: passage.startIndex, to: passage.range(of: click)!.lowerBound)
            guard let ctx = Segmenter.word(at: index, in: Array(passage), dict: dict) else { continue }
            let senses = dict.senses(for: ctx.word)
            let w = ctx.word == wantWord
            if w { wordOK += 1 }
            var line = "\(w ? "✓" : "✗") \(ctx.word)"
            do {
                let t = Date()
                let c = try await SenseChooser.choose(for: ctx, senses: senses)
                totalMs += Int(Date().timeIntervalSince(t) * 1000)
                let gloss = senses[c.senseNumber - 1].gloss
                let s = wantSense.isEmpty || gloss.localizedCaseInsensitiveContains(wantSense)
                if s { senseOK += 1 }
                let hasNote = NotesStore.note(ctx.word, senses[c.senseNumber - 1]) != nil
                line += "  sense \(s ? "✓" : "✗") [\(Pinyin.marked(senses[c.senseNumber - 1].pinyin))] \(gloss)  | here: \(c.meaningHere)\(c.viaTranslation ? " (via translation)" : "")\(hasNote ? " | NOTE" : "")"
                if !c.note.isEmpty { line += "\n      note: \(c.note)" }
            } catch {
                failures += 1
                line += "  ERROR \(error)"
            }
            print("\(passage)  \(line)")
        }
        let n = cases.count
        print("\nwords \(wordOK)/\(n)  senses \(senseOK)/\(n)  errors \(failures)  avg \(totalMs / max(n - failures, 1)) ms")
    }

    /// Draws the popup for a lookup into a PNG, to check the design without the hotkey.
    @MainActor
    static func render(passage: String, click: String, to url: URL) async throws {
        let dict = try CEDict.load()
        guard let r = passage.range(of: click),
              var ctx = Segmenter.word(at: passage.distance(from: passage.startIndex, to: r.lowerBound), in: Array(passage), dict: dict)
        else { print("no word"); return }
        // A one-character click draws that character's card, with the word it's in.
        let at = passage.distance(from: passage.startIndex, to: r.lowerBound)
        if click.count == 1 { ctx = Segmenter.context(for: at..<(at + 1), in: Array(passage)) }
        let senses = dict.senses(for: ctx.word)
        let state = LookupState(context: ctx, senses: senses, phase: .choosing)
        // LONGYAN_RENDER_STATE: "reading" (before the model's pick), "all" (Show All open),
        // "pinned" (the pin on). For comparing the Windows card's states (scripts/card-gallery.sh).
        let look = ProcessInfo.processInfo.environment["LONGYAN_RENDER_STATE"] ?? ""
        _ = await LocalModel.isAvailable()
        if look != "reading", SenseChooser.canChoose, !senses.isEmpty, state.grammar == nil {
            state.choice = try await SenseChooser.choose(for: ctx, senses: senses)
            if let wording = ProcessInfo.processInfo.environment["LONGYAN_RENDER_MEANING"] { state.choice?.meaningHere = wording }
            state.phase = .chosen
        }
        if let w = Segmenter.enclosingWord(of: ctx.wordRange, in: ctx.passage, dict: dict) {
            let whole = Segmenter.context(for: w, in: ctx.passage), ws = dict.senses(for: whole.word)
            let c = ws.count > 1 ? try? await SenseChooser.choose(for: whole, senses: ws) : nil
            state.partOf = .init(word: whole.word, pinyin: ws[safe: (c?.senseNumber ?? 1) - 1]?.pinyin ?? "",
                                 meaning: c?.meaningHere ?? ws.first.map { Gloss.short($0.gloss) })
        }
        if look == "all" { state.showAllSenses = true }
        // LONGYAN_RENDER_PICK=N: the reader picked meaning N (0-based) over the model's, which
        // shows Back to (the gallery's word-picked).
        if let n = ProcessInfo.processInfo.environment["LONGYAN_RENDER_PICK"].flatMap(Int.init) {
            state.suggested = state.choice
            state.pick(n)
        }
        let wasPinned = CardPin.shared.isOn
        if look == "pinned" { CardPin.shared.isOn = true }
        defer { if look == "pinned" { CardPin.shared.isOn = wasPinned } }
        try await writePNG(CardChrome(layout: renderLayout(.word)) { LookupView(state: state) }, to: url)
        print("wrote \(url.path)")
    }

    /// For longyan.app's demo: what the word card shows for every word of `sentence`, and what
    /// the phrase card shows for every run of two or more words, worked out by the cards' own
    /// state classes so the website's copy of the card matches the app's.
    @MainActor
    static func siteJSON(_ sentence: String, everySelection: Bool = true) async throws {
        let dict = try CEDict.load()
        let passage = Array(sentence)
        _ = await LocalModel.isAvailable()
        func syl(_ p: String) -> [[String: Any]] { Pinyin.syllables(p).map { ["t": $0.text, "tone": $0.tone] } }
        func noteJSON(_ n: StoredNote?) -> Any { n.map { ["tag": $0.tag, "text": $0.note] as [String: Any] } ?? NSNull() }
        var words: [String: Any] = [:]
        func addWord(_ w: String) {
            guard words[w] == nil else { return }
            words[w] = dict.senses(for: w).map { s -> [String: Any] in
                ["pinyin": s.pinyin, "marked": Pinyin.marked(s.pinyin), "syl": syl(s.pinyin),
                 "pos": PartOfSpeech.of(s.gloss)?.label ?? NSNull(), "listed": Gloss.listed(s.gloss),
                 "short": Gloss.short(s.gloss), "readable": Gloss.readable(s.gloss),
                 "hasNote": NotesStore.hasExactNote(w, s), "note": noteJSON(NotesStore.note(w, s))]
            }
        }
        let full = Selection(passage: passage, range: 0..<passage.count, bounds: nil, source: .focused, appName: nil).trimmed()
        let tokens = Segmenter.phrase(full.range, in: passage, dict: dict)
        var tokenJSON: [[String: Any]] = []
        for t in tokens { tokenJSON.append(["text": t.text, "range": [t.range.lowerBound, t.range.upperBound]]) }
        // Every selection a reader can make, one character to the whole sentence, read as
        // App.show reads it: trimmed of punctuation at its ends, widened to whole words (a lone
        // character is left alone), then a word card or a phrase card for what that leaves.
        // Just the words with `everySelection` off.
        var selections: [String: Any] = [:]
        var wordRanges = Set<Range<Int>>(), phraseRanges = Set<Range<Int>>()
        if !everySelection {
            for t in tokens where t.text.contains(where: isCJK) { wordRanges.insert(t.range) }
        }
        for a in passage.indices where everySelection {
            for b in (a + 1)...passage.count {
                let s = Selection(passage: passage, range: a..<b, bounds: nil, source: .focused, appName: nil).trimmed()
                guard s.hasChinese else { continue }
                let w = s.wholeWords(dict: dict)
                let single = w.isOneWord(dict: dict)
                if single { wordRanges.insert(w.range) } else { phraseRanges.insert(w.range) }
                selections["\(a)-\(b)"] = [w.range.lowerBound, w.range.upperBound, single ? 1 : 0]
            }
        }
        var cards: [String: Any] = [:]
        for range in wordRanges.sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }) {
            let text = String(passage[range])
            addWord(text)
            // As App.showWord does for a selection of one word.
            let context = Segmenter.context(for: range, in: passage)
            var senses = dict.senses(for: context.word)
            let grammar = GrammarWords.entry(context.word, in: passage, at: range.lowerBound)
            let modelReady = SenseChooser.canChoose && !senses.isEmpty && grammar == nil
            if !modelReady, grammar == nil, case let i = dict.everydayIndex(for: context.word, in: senses), i > 0 {
                senses.insert(senses.remove(at: i), at: 0)
            }
            let state = LookupState(context: context, senses: senses,
                                    phase: modelReady ? .choosing : .dictionaryOnly(senses.isEmpty ? "not in dictionary" : SenseChooser.noPickerReason))
            var partRange: Range<Int>?
            if let r = Segmenter.enclosingWord(of: range, in: passage, dict: dict) {
                let whole = Segmenter.context(for: r, in: passage), ws = dict.senses(for: whole.word)
                let settled = ws.count == 1 ? 1 : NoteCues.senseNumber(whole.word, at: r, in: passage, senses: ws)
                let c = settled == nil && ws.count > 1 ? try? await SenseChooser.choose(for: whole, senses: ws) : nil
                let sense = ws[safe: (settled ?? c?.senseNumber ?? 1) - 1]
                state.partOf = .init(word: whole.word, pinyin: sense?.pinyin ?? "",
                                     meaning: c?.meaningHere ?? sense.map { Gloss.short($0.gloss) })
                partRange = r
                wordRanges.insert(r)
            }
            if modelReady {
                do { state.receive(try await SenseChooser.choose(for: context, senses: senses)) }
                catch { state.phase = error is NoSenseFits ? .dictionaryOnly("no listed meaning was picked for this sentence") : .failed("\(error)") }
            }
            var phase = "chosen"
            if case .dictionaryOnly(let why) = state.phase { phase = "Dictionary order · " + why }
            if case .failed = state.phase { phase = "Dictionary order · couldn't place this word in the sentence" }
            cards["\(range.lowerBound)-\(range.upperBound)"] = [
                "word": context.word,
                "chosen": state.choice.map { $0.senseNumber } ?? NSNull(),
                "meaning": state.choice?.meaningHere ?? NSNull(),
                "contextual": state.isContextual,
                "viaTranslation": state.choice?.viaTranslation ?? false,
                "header": syl(state.headerPinyin),
                "phase": phase,
                "grammar": grammar.map { g in ["summary": g.summary, "listed": senses.indices.filter { g.listed(senses).contains(senses[$0]) }] as [String: Any] } ?? NSNull(),
                "partOf": state.partOf.map { p -> [String: Any] in
                    ["word": p.word, "pinyin": Pinyin.marked(p.pinyin), "meaning": p.meaning ?? NSNull(),
                     "range": partRange.map { [$0.lowerBound, $0.upperBound] } ?? NSNull()]
                } ?? NSNull(),
                "speech": state.speech.text,
            ] as [String: Any]
        }
        // A part's whole word opens from its card: make sure that one is here too.
        for r in wordRanges where cards["\(r.lowerBound)-\(r.upperBound)"] == nil {
            FileHandle.standardError.write("missing card for whole word \(String(passage[r]))\n".data(using: .utf8)!)
        }
        // Every phrase a selection can come to, as App.showPhrase and PhrasePrep do it.
        var phrases: [String: Any] = [:]
        for range in phraseRanges.sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }) {
            let selection = Selection(passage: passage, range: range, bounds: nil, source: .focused, appName: nil)
            let state = PhraseState(selection: selection, dict: dict)
            var translation: String?
            if await LocalModel.isAvailable() {
                translation = try? await LocalModel.translate(selection.text, context: Segmenter.translationContext(for: range, in: passage), dict: dict)
            }
            if translation == nil { translation = try? await Translator.translate(selection.text) }
            state.translation = translation
            var misses: [Int: String] = [:]
            let picks = await PhraseState.resolve(state.tokens, in: passage, dict: dict, translation: translation,
                                                  onMiss: { id, why in misses[id] = why })
            state.apply(picks)
            for (id, why) in misses where state.choices[id] == nil { state.failures[id] = why }
            let rows = state.tokens.map { t -> [String: Any] in
                addWord(t.text)
                let senses = state.senses[t.id] ?? []
                let shown = state.shownSense(t)
                let listed = state.grammarEntry(t)?.listed(senses)
                let preview = senses.preview(chosen: shown)
                let collapsed = senses.indices.filter { (listed?.contains(senses[$0]) ?? preview.contains($0)) || (listed != nil && state.grammar(t) == nil && $0 == shown) }
                return ["text": t.text, "start": t.range.lowerBound,
                        "syl": syl(state.pinyin(t)),
                        "gloss": state.gloss(t), "dim": particleWords.contains(t.text), "guess": state.isGuess(t),
                        "failure": state.failures[t.id] ?? NSNull(),
                        "viaTranslation": state.choices[t.id]?.viaTranslation ?? false,
                        "canOpen": state.canOpen(t), "here": state.meaningHere(t) ?? NSNull(),
                        "grammar": state.grammarEntry(t)?.summary ?? NSNull(),
                        "shown": shown ?? NSNull(), "collapsed": collapsed]
            }
            phrases["\(range.lowerBound)-\(range.upperBound)"] = ["text": selection.text, "translation": translation ?? NSNull(), "rows": rows] as [String: Any]
            FileHandle.standardError.write("\(selection.text) → \(translation ?? "-")\n".data(using: .utf8)!)
        }
        let out: [String: Any] = ["sentence": sentence, "tokens": tokenJSON, "words": words, "cards": cards, "phrases": phrases,
                                  "selections": selections]
        let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes])
        print(String(data: data, encoding: .utf8)!)
    }

    @MainActor
    static func renderPhrase(_ text: String, expand: String?, to url: URL) async throws {
        let dict = try CEDict.load()
        let passage = Array(text)
        let selection = Selection(passage: passage, range: 0..<passage.count, bounds: nil, source: .focused, appName: "Safari")
        let state = PhraseState(selection: selection, dict: dict)
        let look = ProcessInfo.processInfo.environment["LONGYAN_RENDER_STATE"] ?? ""
        if look != "translating" {
            state.translation = await LocalModel.isAvailable() ? try? await LocalModel.translate(text) : try? await Translator.translate(text)
        }
        // LONGYAN_RENDER_TRANSLATION: this wording instead of the model's, so the gallery's two
        // drawings of a card show the same text.
        if let t = ProcessInfo.processInfo.environment["LONGYAN_RENDER_TRANSLATION"], !t.isEmpty, look != "translating" { state.translation = t }
        // LONGYAN_RENDER_PENDING=1 draws the card as it looks while senses are still being chosen.
        if ProcessInfo.processInfo.environment["LONGYAN_RENDER_PENDING"] == "1" || look == "pending" || look == "translating" { state.resolving = true }
        else { state.apply(await PhraseState.resolve(state.tokens, in: passage, dict: dict)) }
        if let expand, let token = state.tokens.first(where: { $0.text == expand }) {
            state.toggle(token)
            while state.choosing.contains(token.id) { try await Task.sleep(for: .milliseconds(50)) }
        }
        try await writePNG(CardChrome(layout: renderLayout(.phrase)) { PhraseView(state: state) }, to: url)
        print("wrote \(url.path)")
    }

    @MainActor
    static func renderOnboarding(_ state: String, to url: URL) async throws {
        let ready = AppStatus(dictionary: .ready(entries: 0), shortcut: .ok(StatusFeed.shortcutKeys))
        let status = AppStatus.forcedName.flatMap { AppStatus.forced($0, on: ready) } ?? ready
        let m: OnboardingModel = switch state {
            case "running": .init(trusted: true, download: .idle, found: true, purpose: .running, status: status)
            case "running-noaccess": .init(trusted: false, download: .idle, found: true, purpose: .running, status: AppStatus.forced("no-accessibility", on: ready))
            case "noaccess": .init(trusted: false, download: .idle, found: nil, purpose: .access)
            case "access": .init(trusted: false, download: .idle, found: nil)
            case "checking": .init(trusted: true, download: .idle, found: nil)
            case "nospace": .init(trusted: true, download: .idle, found: false, spaceProblem: "needs 3.7 GB free and the disk has 2.1 GB")
            case "downloading": .init(trusted: true, download: .downloading(0.42), found: false, timeLeft: "About 4 minutes left")
            case "verifying": .init(trusted: true, download: .verifying, found: false)
            case "failed": .init(trusted: true, download: .failed("The network connection was lost."), found: false)
            case "done": .init(trusted: true, download: .done, found: true)
            case "ollama": .init(trusted: true, download: .idle, found: true, ollama: true)
            case "file": .init(trusted: true, download: .idle, found: true)
            default: .init(trusted: true, download: .idle, found: false)
            }
        try await writePNG(OnboardingView(model: m) {}.background(Color(nsColor: .windowBackgroundColor)), to: url)
    }

    /// The app's status, as the menu's top line would say it. `--status all` then lists every
    /// state with its sentence and its JSON. LONGYAN_STATUS=<state> forces one.
    @MainActor
    private static func status(entries: Int, all: Bool) async {
        _ = await LocalModel.isAvailable()
        StatusCenter.shared.set(dictionary: .ready(entries: entries))
        StatusFeed.refresh()
        let now = StatusCenter.shared.current
        if let forced = ProcessInfo.processInfo.environment["LONGYAN_STATUS"], AppStatus.forced(forced) == nil {
            print("LONGYAN_STATUS=\(forced) isn't a state: see --status all")
        }
        print("status: \(now.headline.rawValue)")
        if let sentence = now.sentence { print("says: \(sentence)") }
        print("status json: \(statusJSON(now))")
        guard all else { return }
        for h in AppStatus.Headline.allCases {
            guard let s = AppStatus.forced(h.rawValue, on: AppStatus(dictionary: .ready(entries: entries), shortcut: .ok("⌃⌥L"))) else { continue }
            print("\(h.rawValue)\t\(s.sentence ?? "(nothing to say)")\t\(statusJSON(s))")
            // The JSON must read back as the same value.
            let back = try? JSONDecoder().decode(AppStatus.self, from: Data(statusJSON(s).utf8))
            if back != s { print("  MISMATCH: read back as \(back.map(statusJSON) ?? "nothing")") }
        }
        // What a card says in each state when it has no pick or no translation (AppStatus.noPickLine).
        for h in AppStatus.Headline.allCases {
            guard let s = AppStatus.forced(h.rawValue) else { continue }
            print("card\t\(h.rawValue)\tDictionary order · \(s.noPickLine(.noModel))\t\(s.noPickStatus(.noAnswer))\tNo translation · \(s.noTranslationLine)")
        }
        for (name, origin) in [("the word is all the text", ReadOrigin(source: .focused, context: .whole)),
                               ("copied", ReadOrigin(source: .clipboard, context: ReadOrigin.Context.none)),
                               ("only the selection was read", ReadOrigin(source: .focused, context: ReadOrigin.Context.none))] {
            let line = now.noPickStatus(.alone(origin))
            print("card\t\(name)\t\(line.isEmpty ? "(no line)" : line)")
        }
        print("card\tnone fit\t\(now.noPickStatus(.noneFit))")
        // The model's fact from each mix of today's signals.
        typealias M = AppStatus.ModelSignals
        let cases: [(String, M)] = [
            ("file here", M(hasFile: true)),
            ("file here, no memory at the last try", M(hasFile: true, problem: .noMemory)),
            ("file here, won't load", M(hasFile: true, fileUnloadable: true)),
            ("file won't load, new download failed", M(hasFile: true, fileUnloadable: true, download: .failed("x"))),
            ("file here, an old download failed", M(hasFile: true, download: .failed("x"))),
            ("no file", M()),
            ("no file, Ollama has it", M(served: true)),
            ("no file, Apple's model works", M(systemPicker: true)),
            ("no file, download failed", M(download: .failed("x"))),
            ("no file, downloading", M(download: .downloading(0.5))),
            ("no file, checking the download", M(download: .verifying)),
            ("Apple's Model Only chosen, Apple's model works", M(enabled: false, hasFile: true, systemPicker: true)),
            ("Apple's Model Only chosen, Apple's model can't run", M(enabled: false, hasFile: true)),
            ("PC too slow", M(hasFile: true, problem: .tooSlow)),
            ("x64 app on an ARM PC", M(hasFile: true, problem: .needsArm64)),
        ]
        for (name, signals) in cases { print("signals\t\(name)\t\(AppStatus.Model(signals).code)") }
    }

    /// --menu prints the menu bar menu's lines; --render-menu <out.png> draws them. With
    /// LONGYAN_STATUS=<state>, in that state.
    @MainActor
    private static func menu(_ args: [String]) async throws {
        _ = NSApplication.shared
        _ = await LocalModel.isAvailable()
        StatusCenter.shared.set(dictionary: .ready(entries: try CEDict.load().entryCount))
        let menu = AppDelegate().makeMenu()
        if args[1] == "--menu" { print(MenuListing.text(menu)); return }
        guard args.count >= 3 else { print("usage: --render-menu <out.png>"); return }
        try await writePNG(MenuListing.Picture(rows: MenuListing.rows(menu)), to: URL(fileURLWithPath: args[2]))
        print("wrote \(args[2])")
    }

    private static func statusJSON(_ s: AppStatus) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
    }

    /// AppKit drawing must happen on the main thread.
    @MainActor
    static func writePNG<V: View>(_ view: V, to url: URL) async throws {
        _ = NSApplication.shared
        // LONGYAN_RENDER_CLEAR=1 leaves out the backdrop: just the card, on transparency (for the website).
        let clear = ProcessInfo.processInfo.environment["LONGYAN_RENDER_CLEAR"] == "1"
        let host = NSHostingView(rootView: view.environment(\.renderingSnapshot, true)
            .padding(clear ? 0 : 12).background(clear ? Color.clear : Color(nsColor: .underPageBackgroundColor)))
        if let mode = ProcessInfo.processInfo.environment["LONGYAN_APPEARANCE"] {
            host.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
        }
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        // Drawn in sRGB, as on screen: the default bitmap is Generic RGB, which blends
        // translucent fills and text lighter than the screen does.
        guard let cached = host.bitmapImageRepForCachingDisplay(in: host.bounds),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cached.pixelsWide, pixelsHigh: cached.pixelsHigh,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB)
        else { return }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Held-out sentences (never used as examples) for words with a noted sense.
    /// (passage, word, expected gloss substring, should the noted sense win?)
    static let noteCases: [(String, String, String, Bool)] = [
        ("奶奶上个月走了，全家人都很难过。", "走", "to die", true),
        ("他父亲前年就走了，是癌症。", "走", "to die", true),
        ("时间不早了，我们走吧。", "走", "", false),
        ("他刚走，你晚来了五分钟。", "走", "", false),
        ("他给医生塞了一个红包。", "红包", "bribe", true),
        ("这位法官从来不收红包。", "红包", "bribe", true),
        ("过年的时候孩子们都收到了很多红包。", "红包", "gift", true),
        ("参加婚礼要准备红包。", "红包", "gift", true),
        ("他靠关系找到了工作。", "关系", "guanxi", true),
        ("我和他的关系很好。", "关系", "relation", false),
        ("一点小意思，不成敬意。", "意思", "token", true),
        ("你说的这句话是什么意思？", "意思", "meaning", false),
        ("他太老实了，总是被人骗。", "老实", "naive", true),
        ("这孩子很老实，从来不撒谎。", "老实", "honest", false),
        ("你这个东西，怎么能这样对你妈说话？", "东西", "person", true),
        ("桌子上的东西是谁的？", "东西", "thing", false),
        ("他现在在网上很红。", "红", "popular", false),
        ("中医说她气血不足。", "气", "qi", true),
        ("他气得脸都红了。", "气", "angry", false),
        ("我的机场又不能用了，上不了谷歌。", "机场", "Shadowsocks", true),
        ("我们打车去机场吧。", "机场", "airport", false),
        ("周五下午大家都在公司摸鱼。", "摸鱼", "loaf", true),
        ("孩子们在池塘里摸鱼摸虾。", "摸鱼", "catch fish", false),
        ("考研的人越来越多，太卷了。", "卷", "compete", true),
        ("她把头发卷了起来。", "卷", "roll", false),
        ("新买的电脑摔坏了，真心疼。", "心疼", "grudge", true),
        ("吃火锅吃得上火了，喉咙疼。", "上火", "internal heat", true),
        ("他为这件事上火，跟老婆吵了一架。", "上火", "angry", false),
        ("你这身打扮太土了。", "土", "unsophisticated", true),
        ("花盆里的土太干了。", "土", "earth", false),
        // Second batch: words given examples later, plus paraphrase coverage.
        ("他在会上被领导当众批评，一点面子都没有。", "面子", "prestige", true),
        ("这个沙发的面子破了，得换一块布。", "面子", "surface", false),
        ("这次他帮我搬家，我欠他一个人情。", "人情", "favor", true),
        ("没有北京户口，买房要交五年社保。", "户口", "registered residence", true),
        ("工作太累了，我只想躺平。", "躺平", "opt out", true),
        ("他一进门就躺平在床上睡着了。", "躺平", "lie stretched out", false),
        ("清明那天，我们全家去给外婆扫墓。", "清明", "Tomb Sweeping", true),
        ("小时候她和婆婆住在一起，婆媳关系很紧张。", "婆婆", "husband's mother", true),
        ("师傅，麻烦在前面路口停一下。", "师傅", "form of address", true),
        ("他在店里跟着师傅学做面包。", "师傅", "master", false),
        ("别跟这种小人计较。", "小人", "nasty person", true),
        ("考了三年，他终于不纠结了，决定出国。", "纠结", "struggle", true),
        ("他是东北人，特别能喝酒。", "东北", "Manchuria", true),
        ("飞机朝东北方向飞去。", "东北", "northeast", false),
        ("我妈看了那段视频，当场就破防了。", "破防", "emotional defenses", true),
        ("解放以后，他家分到了土地。", "解放", "Communists' victory", true),
        ("周末终于不用上班，感觉整个人都解放了。", "解放", "to liberate", false),
        ("这家公司有很多奇葩规定。", "奇葩", "outlandish", true),
        ("他这人太世故，说话从不得罪人。", "世故", "worldly-wise", true),
        ("饺子是北方人过年必吃的。", "饺子", "dumpling", true),
        ("他请大家吃饭，说今天他请客。", "请客", "invite", true),
        ("开会的时候，他总是很低调，不多说话。", "低调", "low-key", true),
    ]

    static func evalNotes(dict: CEDict) async throws {
        var right = 0, falseNotes = 0
        for (passage, word, want, noted) in noteCases {
            let index = passage.distance(from: passage.startIndex, to: passage.range(of: word)!.lowerBound)
            let ctx = Segmenter.context(for: index..<(index + word.count), in: Array(passage))
            let senses = dict.senses(for: word)
            var batched: SenseChoice?
            if ProcessInfo.processInfo.environment["LONGYAN_BATCH"] == "1" {
                // As in a phrase card: every ambiguous word of the sentence picked in one request.
                let chars = Array(passage)
                let tokens = Segmenter.phrase(0..<chars.count, in: chars, dict: dict)
                let picks = await PhraseState.resolve(tokens, in: chars, dict: dict)
                batched = tokens.first { $0.range.lowerBound == index && $0.text == word }.flatMap { picks[$0.id] }
                if batched == nil { print("- \(passage)  (\(word) not a phrase token)"); continue }
            }
            let c: SenseChoice? = if let batched { batched } else { try? await SenseChooser.choose(for: ctx, senses: senses) }
            guard let c else {
                print("? \(passage)  → model refused; dictionary order")
                continue
            }
            let sense = senses[c.senseNumber - 1]
            // Judge by the note shown: the expected sense's note (or none), whichever paraphrase carried it.
            let shown = NotesStore.hasExactNote(word, sense) ? NotesStore.note(word, sense)?.note : nil
            let expectedSense = want.isEmpty ? nil : senses.first { $0.gloss.localizedCaseInsensitiveContains(want) }
            let expectedNote = expectedSense.flatMap { NotesStore.hasExactNote(word, $0) ? NotesStore.note(word, $0)?.note : nil }
            let ok = shown == expectedNote && (noted ? shown != nil : true)
            if ok { right += 1 }
            if let shown, shown != expectedNote { falseNotes += 1 }
            print("\(ok ? "✓" : "✗") \(passage)  → \(sense.gloss.prefix(45))\(shown != nil ? "  [NOTE]" : "")")
        }
        print("\nright \(right)/\(noteCases.count), wrong notes shown \(falseNotes)")
    }

    /// A card layout for test renders; LONGYAN_CARD_SCALE sets the zoom (default 1).
    @MainActor
    static func renderLayout(_ kind: CardLayout.Kind) -> CardLayout {
        let layout = CardLayout(kind: kind)
        let scale = Double(ProcessInfo.processInfo.environment["LONGYAN_CARD_SCALE"] ?? "") ?? 1
        layout.zoom = scale
        layout.width = layout.baseWidth * scale
        // The card's buttons as they appear in the app (nothing is copied or read aloud here).
        layout.copyText = { "" }
        layout.speech = { SpeechPlan(text: "", help: "") }
        // LONGYAN_RENDER_ANKI=1 draws the Anki button too, as when Anki is open.
        if ProcessInfo.processInfo.environment["LONGYAN_RENDER_ANKI"] == "1" { layout.anki = AnkiButtonModel(note: { nil }) }
        return layout
    }
}

/// How often the model's picks were right at each level of its confidence, for deciding
/// below what confidence a pick shouldn't be trusted. Picks without a confidence (Apple's
/// model, a written reply, words settled by rules) are left out.
struct Calibration {
    static let bands: [(floor: Double, label: String)] = [(0.9, "90%+"), (0.7, "70-90%"), (0.5, "50-70%"), (0, "under 50%")]
    private var counts = [(right: Int, all: Int)](repeating: (0, 0), count: bands.count)

    mutating func add(_ word: String, _ n: Int, right: Bool) {
        guard let p = LocalModel.confidence(word, picked: n) else { return }
        let b = Self.bands.firstIndex { p >= $0.floor }!
        counts[b].all += 1
        if right { counts[b].right += 1 }
        if ProcessInfo.processInfo.environment["LONGYAN_TRACE"] == "1" { print(String(format: "    · %@ %@ at %.0f%%", word, right ? "right" : "wrong", p * 100)) }
    }

    func report() {
        guard counts.contains(where: { $0.all > 0 }) else { return }
        print("confidence: " + zip(Self.bands, counts).map { "\($0.label) \($1.right) of \($1.all) correct" }.joined(separator: ", "))
    }
}

/// Whether a translation contains a wanted phrase as whole words, for the T evals: "ok" doesn't
/// match "look". Short phrases may take an ending ("pay" matches "pays", "paid" is listed
/// separately); phrases with spaces at the edges or not starting with a letter match as written.
func containsPhrase(_ phrase: String, in text: String) -> Bool {
    let p = phrase.lowercased(), t = text.lowercased()
    guard p.trimmingCharacters(in: .whitespaces) == p, p.first?.isLetter == true else { return t.contains(p) }
    let stems: Set<String> = ["stud", "smil"]
    let end = p.count <= 4 && !stems.contains(p) ? "(s|es|ed|d|ing|ly|n|ped|ted|ting|ping|ning)?\\b" : ""
    let pattern = "\\b" + NSRegularExpression.escapedPattern(for: p) + end
    return t.range(of: pattern, options: .regularExpression) != nil
}
