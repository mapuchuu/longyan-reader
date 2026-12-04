import Foundation
import LongyanCore

/// Measuring runs. They read the model's own record of each request (EmbeddedModel.Call) and
/// change nothing about a request.
///   --bench FILE           one item per line: kind<TAB>text with the selection in 【】
///                          kinds: word, phrase (both open the card the app would open for the
///                          selection), translate (the selection's translation alone), more (a
///                          phrase card whose reader then asks for the next rows: PhrasePrep
///                          as the app runs it, then `extend`; `picksFirst` is before that).
///                          A kind that starts with ! is a warm-up: run, and left out of the summary.
///   --bench-reload N FILE  lets the model go (or only its saved states, or nothing) and loads
///                          it again, N times each, timing the first card after
///   --bench-cancel FILE [ms]  --bench, but every second item is first asked for and cancelled
///                          while the model is reading its prompt (`ms` into it, 15 by default),
///                          then asked again and left to finish. `#prompts` and `#answers` must
///                          equal --bench's on the same file: a stopped read leaves nothing
///                          behind. Each cancel prints how long the model took to be free.
///                          Every other one of them is instead stopped from inside llama, at
///                          the first thing it asks (as a CPU stops a read): "inside a piece".
///
/// Output: `#name<TAB>…` lines, and one JSON object per item. Each item's `calls` are the
/// model requests it made: k kind, p prompt tokens, n tokens the model had to read, o tokens
/// written (numbers, for a pick), r what the read started from (none, prefix, whole), and
/// pms / oms / sms milliseconds reading, answering and saving states.
/// Tokens, calls and the two hashes carry over between machines; milliseconds and megabytes
/// are this machine's.
///   #prompts  a hash of every call's kind and prompt size, in order: it moves when a request
///             is added, dropped or reordered, or when a prompt gains or loses a token.
///   #answers  a hash of every pick and translation.
/// LONGYAN_BENCH_HOLD=seconds keeps the process alive at the end (its pid is printed), to
/// measure it from outside.
enum Bench {
    static func memory() -> (footprint: Double, resident: Double) {
        var info = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return kr == KERN_SUCCESS ? (Double(info.phys_footprint) / 1e6, Double(info.resident_size) / 1e6) : (-1, -1)
    }
    static func mem(_ label: String) {
        let m = memory()
        print(String(format: "#mem\t%@\tfootprint %.0f MB\tresident %.0f MB", label, m.footprint, m.resident))
    }
    static func ms(_ t: Date) -> Double { tenth(Date().timeIntervalSince(t) * 1000) }
    static func tenth(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    struct Item { let kind: String; let selection: Selection; var warmUp: Bool { kind.hasPrefix("!") } }
    static func items(_ path: String) throws -> [Item] {
        try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard f.count == 2, let a = f[1].firstIndex(of: "【"), let b = f[1].firstIndex(of: "】") else { return nil }
            let lo = f[1].distance(from: f[1].startIndex, to: a), hi = f[1].distance(from: f[1].startIndex, to: b) - 1
            let passage = Array(f[1].replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: ""))
            guard lo < hi, hi <= passage.count else { return nil }
            return Item(kind: f[0], selection: Selection(passage: passage, range: lo..<hi, bounds: nil, source: .focused, appName: nil).trimmed())
        }
    }

    struct Result {
        var line: [String: Any]
        var calls: [EmbeddedModel.Call]
        /// The picks and translation, as text, for the answers hash.
        var answers: String
        var ms: Double
    }

    /// What the app does for this selection (AppDelegate.show / prepare), without the card.
    @MainActor static func runOne(_ item: Item, dict: CEDict) async -> Result {
        let selection = item.selection.wholeWords(dict: dict)
        var out: [String: Any] = ["kind": item.kind, "chars": selection.range.count, "passage": selection.passage.count]
        var answers = ""
        _ = EmbeddedModel.takeCalls()
        var earlier: [EmbeddedModel.Call] = []
        let t = Date()
        let kind = item.kind.replacingOccurrences(of: "!", with: "")
        if kind == "translate" {
            let r = try? await LocalModel.translate(selection.text, context: Segmenter.translationContext(for: selection.range, in: selection.passage), dict: dict)
            out["ok"] = r != nil
            out["translation"] = r ?? ""
            answers = r ?? "-"
        } else if kind == "more", !selection.isOneWord(dict: dict) {
            out["card"] = "phrase"
            let limit = ModelPolicy.current.rowLimit
            let state = PhraseState(selection: selection, dict: dict)
            let prep = PhrasePrep(selection, dict: dict)
            state.follow(prep)
            await prep.finished()
            func numbers() -> [Int] { state.tokens.map { state.choices[$0.id]?.senseNumber ?? 0 } }
            out["tokens"] = state.tokens.count
            out["words"] = state.tokens.map(\.text)
            out["rowsFirst"] = prep.rows.count
            out["picksFirst"] = numbers()
            earlier = EmbeddedModel.takeCalls()
            out["callsFirst"] = earlier.count
            prep.extend(to: 0..<(2 * limit))
            await prep.finished()
            out["rows"] = prep.rows.count
            out["translation"] = state.translation ?? ""
            out["picks"] = numbers()
            answers = (state.translation ?? "-") + " | " + numbers().map(String.init).joined(separator: " ")
        } else if selection.isOneWord(dict: dict) {
            out["card"] = "word"
            let context = Segmenter.context(for: selection.range, in: selection.passage)
            let opening = LookupState.opening(context, dict: dict, origin: selection.wordOrigin)
            out["word"] = context.word
            out["senses"] = opening.state.senses.count
            out["modelReady"] = opening.modelReady
            if opening.modelReady {
                let c = try? await SenseChooser.choose(for: context, senses: opening.state.senses)
                out["ok"] = c != nil
                out["pick"] = c?.senseNumber ?? 0
                answers = "\(c?.senseNumber ?? 0)"
            }
            out["pickMs"] = ms(t)
            if let p = opening.partPick {
                let c = try? await SenseChooser.choose(for: p.context, senses: p.senses)
                out["partOfPick"] = c?.senseNumber ?? 0
                answers += " part \(c?.senseNumber ?? 0)"
            }
        } else {
            out["card"] = "phrase"
            let tokens = Segmenter.phrase(selection.range, in: selection.passage, dict: dict)
            let ambiguous = PhraseState.ambiguous(tokens, in: selection.passage, dict: dict)
            out["tokens"] = tokens.count
            out["words"] = tokens.map(\.text)
            out["ambiguous"] = ambiguous.count
            out["oneSense"] = tokens.filter { dict.senses(for: $0.text).count == 1 }.count
            out["noSense"] = tokens.filter { dict.senses(for: $0.text).isEmpty }.count
            var firstText: Double?
            let tr = try? await LocalModel.translate(selection.text, context: Segmenter.translationContext(for: selection.range, in: selection.passage), dict: dict,
                                                     partial: { _ in if firstText == nil { firstText = ms(t) } })
            out["translation"] = tr ?? ""
            out["firstTextMs"] = firstText ?? -1
            out["translationMs"] = ms(t)
            var firstPick: Double?
            // The rows the card shows, as PhrasePrep asks.
            let picks = await PhraseState.resolve(tokens, in: selection.passage, dict: dict, translation: tr, rows: 0..<ModelPolicy.current.rowLimit, onPick: { _, _ in
                if firstPick == nil { firstPick = ms(t) }
            })
            out["firstPickMs"] = firstPick ?? -1
            let numbers = tokens.map { picks[$0.id]?.senseNumber ?? 0 }
            out["picks"] = numbers
            answers = (tr ?? "-") + " | " + numbers.map(String.init).joined(separator: " ")
        }
        let total = ms(t)
        out["ms"] = total
        let calls = earlier + EmbeddedModel.takeCalls()
        out["calls"] = calls.map { ["k": $0.kind.rawValue, "p": $0.promptTokens, "n": $0.newTokens, "o": $0.outTokens, "r": $0.reuse.rawValue,
                                    "pms": tenth($0.promptMs), "oms": tenth($0.outMs), "sms": tenth($0.saveMs)] as [String: Any] }
        return Result(line: out, calls: calls, answers: answers, ms: total)
    }

    static func emit(_ d: [String: Any]) {
        // Milliseconds as written (243.8, not 243.80000000000001), and slashes as they are.
        let d = d.mapValues(plain)
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes]) { print(String(decoding: data, as: UTF8.self)) }
    }

    private static func plain(_ v: Any) -> Any {
        if let list = v as? [[String: Any]] { return list.map { $0.mapValues(plain) } }
        if let n = v as? Double, !(v is Int), !(v is Bool) { return NSDecimalNumber(string: String(format: "%.1f", n)) }
        return v
    }

    /// FNV-1a, as longyan-core-check's hashes.
    static func fnv1a(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// The model, loaded and recording, or nil with the reason printed. The header lines.
    @MainActor private static func start(_ mode: String, file: String, count: Int) async -> Bool {
        print("#bench\t\(mode)\t\(file)\t\(count) items")
        print("#machine\t\(ProcessInfo.processInfo.physicalMemory >> 30) GB\t\(ProcessInfo.processInfo.activeProcessorCount) cores")
        print("#profile\t\(MachineProfile.statusLine)")
        print("#note\ttokens, calls and hashes carry over to other machines; ms and MB are this machine's")
        _ = await LocalModel.isAvailable()
        guard LocalModel.backend == .embedded, LocalModel.enabled else { print("#error\tthe built-in model isn't in use (no model file, LONGYAN_BACKEND or LONGYAN_MODEL)"); return false }
        EmbeddedModel.recordCalls(true)
        return true
    }

    @MainActor static func run(_ args: [String]) async throws {
        let started = Date()
        let list = try items(args[2])
        guard await start("run", file: args[2], count: list.count) else { return }
        mem("start")
        let dict = try CEDict.load()
        print("#dictionary\t\(ms(started)) ms")
        guard let loadMs = EmbeddedModel.shared.benchLoad() else { print("#error\tthe model didn't load"); return }
        print("#load\t\(tenth(loadMs)) ms")
        print("#model\t" + EmbeddedModel.shared.benchInfo())
        mem("loaded")
        var counted: [Result] = [], prompts = "", answers = ""
        for item in list {
            let r = await runOne(item, dict: dict)
            emit(r.line)
            guard !item.warmUp else { continue }
            counted.append(r)
            prompts += r.calls.map { "\($0.kind.rawValue) \($0.promptTokens)" }.joined(separator: ",") + "\n"
            answers += r.answers + "\n"
        }
        mem("end")
        let s = EmbeddedModel.shared.memoryState()
        print(String(format: "#states\t%d kept\t%.0f MB", s.states, s.stateMB))

        let calls = counted.flatMap(\.calls)
        func count(_ k: EmbeddedModel.Call.Kind) -> Int { calls.filter { $0.kind == k }.count }
        func count(_ r: EmbeddedModel.Call.Reuse) -> Int { calls.filter { $0.reuse == r }.count }
        let prompt = calls.reduce(0) { $0 + $1.promptTokens }, new = calls.reduce(0) { $0 + $1.newTokens }
        print("#summary\t\(counted.count) items\t\(calls.count) calls\tpick \(count(.pick))\twrite \(count(.write))\tjson \(count(.json))"
              + "\ttoo long \(count(.pickTooLong) + count(.writeTooLong))\tno call \(counted.filter { $0.calls.isEmpty }.count) items")
        print("#tokens\tprompt \(prompt)\tread \(new)\twritten \(calls.reduce(0) { $0 + $1.outTokens })"
              + "\treused \(prompt == 0 ? 0 : (prompt - new) * 100 / prompt)%")
        print("#reuse\tprefix hit \(count(.prefix))\twhole prompt \(count(.whole))\tnone \(count(.none))")
        let times = counted.map(\.ms).sorted()
        func at(_ q: Double) -> Double { times.isEmpty ? 0 : times[min(times.count - 1, Int(Double(times.count) * q))] }
        print("#ms\titems \(tenth(times.reduce(0, +)))\tmedian \(at(0.5))\tp90 \(at(0.9))\tmax \(times.last ?? 0)"
              + "\treading \(tenth(calls.reduce(0) { $0 + $1.promptMs }))\tanswering \(tenth(calls.reduce(0) { $0 + $1.outMs }))"
              + "\tsaving states \(tenth(calls.reduce(0) { $0 + $1.saveMs }))")
        print("#prompts\t\(fnv1a(prompts))")
        print("#answers\t\(fnv1a(answers))")
        if let hold = ProcessInfo.processInfo.environment["LONGYAN_BENCH_HOLD"].flatMap(Double.init) {
            print("#pid\t\(ProcessInfo.processInfo.processIdentifier)")
            fflush(stdout)
            try await Task.sleep(for: .seconds(hold))
        }
    }

    /// Items are run as in `run`, so the two hashes compare with its. A cancelled request
    /// isn't in the model's record of calls (it never finished), so it isn't in `#prompts`.
    @MainActor static func cancel(_ args: [String]) async throws {
        let list = try items(args[2])
        let into = args.count > 3 ? Int(args[3]) ?? 15 : 15
        guard await start("cancel \(into) ms into a read", file: args[2], count: list.count) else { return }
        let dict = try CEDict.load()
        guard let loadMs = EmbeddedModel.shared.benchLoad() else { print("#error\tthe model didn't load"); return }
        print("#load\t\(tenth(loadMs)) ms")
        print("#model\t" + EmbeddedModel.shared.benchInfo())
        var counted: [Result] = [], prompts = "", answers = "", frees: [Double] = []
        var partWay = 0, insidePiece = 0, tooEarly = 0, tooLate = 0, n = 0
        for item in list {
            if !item.warmUp { n += 1 }
            if !item.warmUp, n % 2 == 0 {
                let before = EmbeddedModel.jobCounts
                // Every other one: the stop comes from inside llama, the first time it asks.
                let inside = n % 4 == 0
                if inside { EmbeddedModel.shared.benchStopInsideNextPiece() }
                let doomed = Task { @MainActor in _ = await runOne(item, dict: dict) }
                // Once the model has begun on it, `into` ms more, then the cancel.
                let asked = Date()
                while EmbeddedModel.shared.busy == nil, Date().timeIntervalSince(asked) < 2 { try await Task.sleep(for: .milliseconds(1)) }
                if inside {
                    // Until llama has stopped it, or it answered because llama never asked.
                    while EmbeddedModel.jobCounts.stopped == before.stopped, EmbeddedModel.jobCounts.answered == before.answered,
                          Date().timeIntervalSince(asked) < 5 { try await Task.sleep(for: .milliseconds(1)) }
                } else {
                    try await Task.sleep(for: .milliseconds(into))
                }
                let cancelled = Date()
                doomed.cancel()
                // How long until the model has nothing in hand: when the next request could start.
                let freeMs: Double = await withCheckedContinuation { c in
                    DispatchQueue.global(qos: .userInitiated).async {
                        EmbeddedModel.shared.benchIdle()
                        c.resume(returning: Date().timeIntervalSince(cancelled) * 1000)
                    }
                }
                _ = await doomed.value
                EmbeddedModel.shared.benchIdle()   // whatever the cancelled item still asked on its way out
                let after = EmbeddedModel.jobCounts
                var landed: String
                if inside, EmbeddedModel.shared.benchStopInsideWasTaken(), after.stopped > before.stopped { landed = "inside a piece"; insidePiece += 1 }
                else if after.stopped > before.stopped { landed = "part way"; partWay += 1; frees.append(freeMs) }
                else if after.answered > before.answered { landed = "after its answer"; tooLate += 1 }
                else { landed = "before the model read anything"; tooEarly += 1 }
                emit(["cancelled": item.kind, "landed": landed, "freeMs": tenth(freeMs)])
            }
            let r = await runOne(item, dict: dict)
            emit(r.line)
            guard !item.warmUp else { continue }
            counted.append(r)
            prompts += r.calls.map { "\($0.kind.rawValue) \($0.promptTokens)" }.joined(separator: ",") + "\n"
            answers += r.answers + "\n"
        }
        let s = EmbeddedModel.shared.memoryState()
        print(String(format: "#states\t%d kept\t%.0f MB", s.states, s.stateMB))
        let calls = counted.flatMap(\.calls)
        func count(_ r: EmbeddedModel.Call.Reuse) -> Int { calls.filter { $0.reuse == r }.count }
        print("#summary\t\(counted.count) items\t\(calls.count) calls")
        print("#reuse\tprefix hit \(count(.prefix))\twhole prompt \(count(.whole))\tnone \(count(.none))")
        print("#cancelled\t\(partWay + insidePiece + tooEarly + tooLate) items\tpart way \(partWay)\tinside a piece, by llama \(insidePiece)"
              + "\tbefore the model read anything \(tooEarly)\tafter its answer \(tooLate)")
        let sorted = frees.sorted()
        if !sorted.isEmpty {
            print("#free\tms from the cancel to a free model, for those stopped part way\tmedian \(tenth(sorted[sorted.count / 2]))\tmax \(tenth(sorted.last!))"
                  + "\twithin 50 ms \(sorted.filter { $0 <= 50 }.count) of \(sorted.count)")
        }
        print("#prompts\t\(fnv1a(prompts))")
        print("#answers\t\(fnv1a(answers))")
    }

    @MainActor static func reload(_ args: [String]) async throws {
        let n = Int(args[2]) ?? 10
        let list = try items(args[3])
        guard !list.isEmpty else { print("#error\tno items"); return }
        guard await start("reload \(n)", file: args[3], count: list.count) else { return }
        let dict = try CEDict.load()
        mem("before load")
        let t0 = Date()
        guard let first = EmbeddedModel.shared.benchLoad() else { print("#error\tthe model didn't load"); return }
        print("#load\t\(tenth(first)) ms")
        print("#model\t" + EmbeddedModel.shared.benchInfo())
        mem("loaded")
        _ = await runOne(list[0], dict: dict)
        print("#first card\t\(ms(t0)) ms from the load's start")
        mem("after first card")
        var i = 1
        // What is let go before the timed card: the model (the idle timer, a critical memory
        // notice), the saved states (a memory warning), or nothing.
        for mode in ["model", "states", "none"] {
            for _ in 0..<n {
                // Something in the context first, as after real use.
                _ = await runOne(list[i % list.count], dict: dict); i += 1
                let before = memory()
                var freeMs = 0.0
                switch mode {
                case "model": freeMs = EmbeddedModel.shared.benchFree()
                case "states": EmbeddedModel.shared.benchDropStates()
                default: break
                }
                let freed = memory()
                let t = Date()
                let loadMs = EmbeddedModel.shared.benchLoad() ?? -1
                let r = await runOne(list[i % list.count], dict: dict); i += 1
                emit(["mode": mode, "freeMs": tenth(freeMs), "loadMs": tenth(loadMs), "toCardMs": ms(t), "cardMs": r.ms, "kind": r.line["kind"] ?? "",
                      "footprintBefore": before.footprint.rounded(), "footprintFreed": freed.footprint.rounded(),
                      "residentBefore": before.resident.rounded(), "residentFreed": freed.resident.rounded(), "calls": r.line["calls"] ?? []])
            }
        }
    }
}
