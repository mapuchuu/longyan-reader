import Foundation

/// The trace as totals, for `--trace-summary`: the owner reads this instead of the files.
/// Reads the two files and nothing else; prints counts, shares and medians.
package enum TraceSummary {
    package static func text(in directory: URL) -> String {
        let data = (try? Data(contentsOf: directory.appendingPathComponent("lookups.jsonl"))) ?? Data()
        let lines: [[String: Any]] = data.split(separator: UInt8(ascii: "\n")).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any]
        }
        var out: [String] = []
        let days = Set(lines.compactMap { $0["day"] as? String }).sorted()
        out.append("trace: \(directory.path)")
        guard !lines.isEmpty else {
            out.append("lookups: 0")
            out.append(contentsOf: counters(in: directory))
            return out.joined(separator: "\n")
        }
        out.append("lookups: \(lines.count) over \(days.count) day\(days.count == 1 ? "" : "s") (\(days.first ?? "") to \(days.last ?? ""))")

        func name(_ l: [String: Any], _ key: String) -> String { (l[key] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "-" }
        func share(_ a: Int, _ b: Int) -> String { b == 0 ? "-" : "\(Int((Double(a) / Double(b) * 100).rounded()))%" }
        func wordOnly(_ l: [String: Any]) -> Bool { name(l, "card") == "word" && name(l, "context") != "block" }
        func tally(_ title: String, _ key: (([String: Any]) -> String)) {
            var groups: [String: [[String: Any]]] = [:]
            for l in lines { groups[key(l), default: []].append(l) }
            out.append("")
            out.append(title)
            out.append("  " + ["lookups", "word", "phrase", "hint", "word-only", "share"].map { pad($0, 10) }.joined() + "name")
            for (k, g) in groups.sorted(by: { ($0.value.count, $1.key) > ($1.value.count, $0.key) }) {
                let words = g.filter { name($0, "card") == "word" }.count
                let alone = g.filter(wordOnly).count
                let cells = [g.count, words, g.filter { name($0, "card") == "phrase" }.count, g.filter { name($0, "card") == "hint" }.count, alone]
                out.append("  " + cells.map { pad(String($0), 10) }.joined() + pad(share(alone, words), 10) + k)
            }
        }
        tally("by app (word-only: word cards with no sentence; share is of word cards)") { name($0, "app") }
        tally("by source") { name($0, "source") }
        tally("by app and source") { name($0, "app") + " / " + name($0, "source") }
        tally("by trigger") { name($0, "trigger") }

        let words = lines.filter { name($0, "card") == "word" }
        let alone = words.filter(wordOnly)
        out.append("")
        out.append("word cards: \(words.count), word-only \(alone.count) (\(share(alone.count, words.count))): the word was all the text \(alone.filter { name($0, "context") == "whole" }.count), the app gave the selection only \(alone.filter { name($0, "context") == "none" }.count)")
        func list(_ title: String, _ rows: [[String: Any]], _ key: String) {
            var n: [String: Int] = [:]
            for r in rows { if let v = r[key] as? String { n[v, default: 0] += 1 } }
            guard !n.isEmpty else { return }
            out.append(title + ": " + n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        }
        list("word picks", words, "pick")
        list("no pick because", words, "noPick")
        if !words.isEmpty {
            func noted(_ kind: TraceLine.Note) -> String {
                let n = words.filter { $0["note"] as? String == kind.rawValue }.count
                return "\(kind.rawValue) \(n) (\(share(n, words.count)))"
            }
            out.append("notes shown on word cards: \(noted(.sense)), \(noted(.usage))")
        }
        list("hints", lines.filter { name($0, "card") == "hint" }, "hint")
        let phrases = lines.filter { name($0, "card") == "phrase" }
        if !phrases.isEmpty {
            func sum(_ key: String) -> Int { phrases.reduce(0) { $0 + ($1[key] as? Int ?? 0) } }
            out.append("phrase cards: \(phrases.count), rows \(sum("pieces")), not in the dictionary \(sum("unknown")), more than one meaning \(sum("ambiguous")), picked \(sum("picked")), no pick \(sum("missed")), ready at the click \(phrases.filter { $0["prepared"] as? Bool == true }.count), translated \(phrases.filter { $0["translated"] as? Bool == true }.count)")
        }
        // How the text was looked for: each source that passed, with why.
        var passed: [String: Int] = [:]
        for l in lines { for step in l["steps"] as? [String] ?? [] where !step.hasSuffix(":found") { passed[step, default: 0] += 1 } }
        let readTimes = lines.compactMap { $0["readMs"] as? Int }.sorted()
        if !readTimes.isEmpty {
            out.append("reading: median \(readTimes[readTimes.count / 2]) ms (\(readTimes.count)), a second try \(lines.filter { ($0["tries"] as? Int ?? 1) > 1 }.count)"
                       + (passed.isEmpty ? "" : "; sources that passed: " + passed.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
        }
        out.append("model requests: \(lines.reduce(0) { $0 + ($1["calls"] as? Int ?? 0) })")
        func median(_ rows: [[String: Any]], _ key: String) -> String {
            let v = rows.compactMap { ($0["ms"] as? [String: Any])?[key] as? Int }.sorted()
            return v.isEmpty ? "-" : "\(v[v.count / 2]) ms (\(v.count))"
        }
        out.append("median times: eye to click \(median(lines, "eye")), trigger to card \(median(lines, "open")), word card to its meaning \(median(words, "pick")), phrase card to its rows \(median(phrases, "pick")), translation \(median(phrases, "translation"))")
        out.append(contentsOf: counters(in: directory))
        return out.joined(separator: "\n")
    }

    private static func pad(_ s: String, _ width: Int) -> String { s + String(repeating: " ", count: max(1, width - s.count)) }

    private static func counters(in directory: URL) -> [String] {
        let days = TraceFiles.readCounts(in: directory)
        func total(_ c: Trace.Counter) -> Int { days.values.reduce(0) { $0 + ($1[c.rawValue] ?? 0) } }
        func share(_ a: Int, _ b: Int) -> String { b == 0 ? "-" : "\(Int((Double(a) / Double(b) * 100).rounded()))%" }
        let shown = total(.eyeShown), stayed = total(.eyeStayed), clicked = total(.eyeClicked)
        let same = total(.repickSame), differs = total(.repickDiffers)
        return [
            "",
            "eye: shown \(shown), stayed past \(Trace.dwell) s \(stayed) (\(share(stayed, shown))), clicked \(clicked) (\(share(clicked, shown))), left by itself after 6 s \(total(.eyeTimedOut))",
            "eye on selections the app wouldn't share: \(total(.eyeShownUnreadable))",
            "same word, same place, looked up again: \(same + differs), with a different pick \(differs) (\(share(differs, same + differs)))",
        ]
    }
}
