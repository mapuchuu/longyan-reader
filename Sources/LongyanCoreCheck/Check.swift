import Foundation
import LongyanCore
import llama

/// Runs the shared logic with no system service and prints what it makes of a fixed set of
/// words and sentences, so every platform's build can be compared with the Mac's
/// (scripts/core-check-expected.txt, .github/workflows/core.yml). Run from the repo: it reads
/// Resources/. `--full FILE` also writes every headword's senses and card wording, whose hash
/// is in the summary, to find where two platforms differ.
@main
struct Check {
    @MainActor static func main() {
        let args = CommandLine.arguments
        let fullPath = args.firstIndex(of: "--full").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }

        // FOR THIS CHECK ONLY: one word per Chinese character, so the segmenter's dictionary
        // rules run the same everywhere. The apps use the system's word splitter (see Platform).
        Platform.wordBreaker = OneCharacterBreaker()

        // --parts-of-speech TABLE: TABLE is the Mac app's --gloss-table output; prints the
        // definitions whose part of speech differs without an English tagger, with the Mac's
        // ("-" for none), for Resources/parts-of-speech.tsv (scripts/parts-of-speech.sh).
        if let i = args.firstIndex(of: "--parts-of-speech"), args.indices.contains(i + 1) {
            let text = (try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? ""
            for line in text.split(whereSeparator: \.isNewline) {
                let p = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard p.count == 5 else { continue }
                let mac = String(p[4])
                if (PartOfSpeech.guess(String(p[0]))?.rawValue ?? "-") != mac { print("\(p[0])\t\(mac)") }
            }
            return
        }

        // llama links: the backend starts and the patch's function is there.
        llama_backend_init()
        let patched: @convention(c) (OpaquePointer?, UnsafePointer<llama_token>?, Int32) -> Bool = llama_model_set_output_tokens
        guard UInt(bitPattern: unsafeBitCast(patched, to: UnsafeRawPointer.self)) != 0 else { exit(1) }
        let info = String(cString: llama_print_system_info())
        FileHandle.standardError.write(Data("llama: \(info)\n".utf8))
        print("llama: backend ready, llama_model_set_output_tokens linked")

        let dict: CEDict
        do { dict = try CEDict.load() } catch { print("dictionary: \(error)"); exit(1) }
        print("dictionary: \(dict.entryCount) entries, longest word \(dict.maxWordLength)")
        print("notes: \(NotesStore.shared.count), cues: \(NoteCues.byWord.count) words, examples: \(ExamplesStore.shared.count)")

        print("\n# pinyin")
        for p in ["xue2 sheng1", "lu:4 se4", "Nu:3 er2", "ni3 hao3 ma5", "er4", "liang3", "zhuang4 yuan2", "r5"] {
            print("\(p) -> \(Pinyin.marked(p)) tones \(Pinyin.syllables(p).map(\.tone))")
        }

        print("\n# words")
        for word in ["长", "行", "了", "的", "打", "关系", "關係", "意思", "躺平", "摸鱼", "研究生", "闭关锁国", "干活儿", "冡", "态", "里", "地"] {
            let senses = dict.senses(for: word)
            print("\(word): \(senses.count) senses, model sees \(senses.forModel.count), everyday #\(dict.everydayIndex(for: word, in: senses) + 1), short \"\(shortGloss(senses))\"")
            for (i, s) in senses.prefix(6).enumerated() {
                let note = NotesStore.note(word, s).map { " | note[\($0.tag)] \($0.shown)" } ?? ""
                let pos = PartOfSpeech.guess(s.gloss)?.label ?? "-"
                print("  \(i + 1). \(Pinyin.marked(s.pinyin)) | \(s.gloss) | \(Gloss.listed(s.gloss)) | \(Gloss.short(s.gloss)) | \(pos)\(s.rare ? " | rare" : "")\(note)")
            }
        }

        // Usage notes (usage-notes.json): the senses each shows on, and whether it shows while
        // the pick is pending. Never part of what the model reads.
        print("\n# usage notes")
        print("usage notes: \(UsageNotes.shared.count)")
        for word in ["就", "才", "着", "过", "把", "被", "会", "再", "又", "两", "兩", "关系"] {
            let senses = dict.senses(for: word)
            let on = senses.indices.filter { UsageNotes.note(word, sense: senses[$0], senses: senses) != nil }.map { String($0 + 1) }
            let text = senses.lazy.compactMap { UsageNotes.note(word, sense: $0, senses: senses) }.first?.shown ?? "-"
            let pending = UsageNotes.note(word, sense: nil, senses: senses) == nil ? "none" : "shown"
            print("\(word): on senses \(on.isEmpty ? "-" : on.joined(separator: " ")) of \(senses.count), while picking \(pending) | \(text)")
        }

        print("\n# glosses")
        for g in ["to do sth for sb", "erhua variant of 幹活|干活[gan4 huo2]", "also written 裏|里[li3]", "(bound form) state; condition",
                  "opposite: passive 被動|被动[bei4 dong4]", "also pr. [di4] or [di5] in poetry", "(of a person) clever; bright",
                  "classifier for books", "abbr. for 中國|中国[Zhong1 guo2], China", "lit. to lie flat; fig. to give up, etc"] {
            print("\(g) -> \(Gloss.readable(g)) / \(Gloss.short(g)) / \(PartOfSpeech.guess(g)?.label ?? "-")")
        }

        let sentences = ["他长得很高。", "行不行，这一行很难", "把门的合页撬歪了", "他得了感冒，吃不了饭。", "他們覺得這個問題很難。",
                         "明朝实行海禁，闭关锁国。", "快递员每天晚上都要上夜班分拣包裹。", "2023年我在iPhone上用App学中文。", "我❤️你，真的。"]
        print("\n# segmenter (one character per token)")
        for s in sentences {
            let chars = Array(s)
            let words = Segmenter.phrase(0..<chars.count, in: chars, dict: dict).map(\.text)
            print("\(s) -> \(words.joined(separator: " | "))")
            var clicks: [String] = []
            for i in chars.indices {
                guard let w = Segmenter.word(at: i, in: chars, dict: dict) else { continue }
                let grammar = GrammarWords.entry(w.word, in: chars, at: w.wordRange.lowerBound).map { "(\($0.reading))" } ?? ""
                clicks.append("\(chars[i])=\(w.word)\(grammar)")
            }
            print("  clicks: \(clicks.joined(separator: " "))")
        }

        print("\n# anki")
        let passage = Array("明朝实行海禁，闭关锁国。他长得很高。")
        if let start = passage.firstIndex(of: "锁") {
            let context = WordInContext(word: "闭关锁国", passage: passage, wordRange: (start - 2)..<(start + 2), alternatives: [])
            let state = LookupState(context: context, senses: dict.senses(for: "闭关锁国"), phase: .choosing)
            state.receive(SenseChoice(senseNumber: 1, meaningHere: "to close the country to the outside world"))
            if let note = state.ankiNote {
                print("chinese \(note.chinese) | pinyin \(note.pinyin) | meaning \(note.meaning)")
            }
            print("sentence \(context.sentence) | marked \(context.markedSentence)")
        }

        // Every headword in the dictionary file, as cards show it.
        var full = ""
        var seen = Set<String>()
        let text = (try? String(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/cedict_ts.u8"), encoding: .utf8)) ?? ""
        var headwords: [String] = []
        text.enumerateLines { line, _ in
            // "傳統 传统 [chuan2 tong3] /…/": the simplified form is the second field.
            let fields = line.split(separator: " ", maxSplits: 2)
            guard CEDict.parse(line) != nil, fields.count == 3 else { return }
            let word = String(fields[1])
            if seen.insert(word).inserted { headwords.append(word) }
        }
        var senseCount = 0
        for word in headwords {
            let senses = dict.senses(for: word)
            senseCount += senses.count
            full += "\(word)\t\(dict.everydayIndex(for: word, in: senses))\n"
            for s in senses {
                full += "\t\(Pinyin.marked(s.pinyin))\t\(Gloss.listed(s.gloss))\t\(Gloss.short(s.gloss))\t\(PartOfSpeech.guess(s.gloss)?.label ?? "-")"
                full += NotesStore.note(word, s).map { "\t\($0.shown)" } ?? ""
                full += "\n"
            }
        }
        print("\n# every headword")
        print("headwords \(headwords.count), senses \(senseCount), hash \(fnv1a(full))")
        if let fullPath { try? full.write(toFile: fullPath, atomically: true, encoding: .utf8) }

        // What a pick's prompt can hold (LocalModel's "What longyan-core-check prints about a
        // pick's input" says what each line covers and what it doesn't). A step that must not
        // change what the model reads leaves these lines as they are.
        // `--prompt-lines FILE` writes the lines, to find what moved.
        let linesPath = args.firstIndex(of: "--prompt-lines").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        let extra = (try? String(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/extra-words.u8"), encoding: .utf8)) ?? ""
        var forms: [String] = [], seenForms = Set<String>(), kinds: [String: Int] = [:]
        (text + "\n" + extra).enumerateLines { line, _ in
            guard let entry = CEDict.parse(line) else { return }
            for d in entry.definitions { kinds[LocalModel.definitionKind(d), default: 0] += 1 }
            // As the dictionary keys an entry: "傳統 传统 [chuan2 tong3] /…/" is found as 传统 and as 傳統.
            let f = line.split(separator: " ", maxSplits: 2)
            guard f.count == 3 else { return }
            for form in [String(f[1]), String(f[0])] where seenForms.insert(form).inserted { forms.append(form) }
        }
        var lineHash = FNV(), lineCount = 0, asked = 0, all = ""
        for word in forms {
            let lines = LocalModel.promptLines(for: word, dict: dict)
            lineCount += lines.count
            if lines.count > 1 { asked += 1 }
            let block = word + "\n" + lines.map { $0 + "\n" }.joined()
            lineHash.add(block)
            if linesPath != nil { all += block }
        }
        if let linesPath { try? all.write(toFile: linesPath, atomically: true, encoding: .utf8) }
        let fixed = LocalModel.fixedPromptText()
        print("\n# what a pick reads")
        print("prompt lines \(lineCount), words \(forms.count), with a choice \(asked), hash \(lineHash.hex)")
        print("fixed prompt text: \(fixed.utf8.count) bytes, hash \(fnv1a(fixed))")
        print("pick data: " + LocalModel.pickData().map { "\($0.name) \($0.count) hash \(fnv1a($0.text))" }.joined(separator: ", "))
        print("definition kinds: " + kinds.keys.sorted().map { "\($0) \(kinds[$0]!)" }.joined(separator: ", "))

        // The kind each of a few made-up machines gets, then every line of the policy for one
        // machine of each kind (two PCs, for the thread counts): a change to any number shows
        // here on every platform.
        print("\n# machine policy")
        typealias Machine = (name: String, bytes: UInt64, accelerator: MachineProfile.Accelerator, threads: Int)
        let gb: UInt64 = 1 << 30
        let machines: [Machine] = [
            ("M5 Pro, 48 GB", 48 * gb, .gpu, 18), ("M1, 8 GB", 8 * gb, .gpu, 8), ("Mac, 16 GB", 16 * gb, .gpu, 8),
            ("4-core PC, 8 GB, no GPU", 8 * gb - 200 << 20, .none, 4), ("8-core PC, 16 GB, no GPU", 16 * gb - 200 << 20, .none, 16),
            ("PC, 16 GB less what the firmware keeps, GPU", 16 * gb - 300 << 20, .gpu, 8), ("PC, 12 GB, GPU", 12 * gb, .gpu, 8),
            ("model served by Ollama", 16 * gb, .external, 8), ("memory unreadable", 0, .gpu, 8), ("threads unreadable", 16 * gb, .none, 0),
        ]
        var shown: [MachineProfile] = []
        let columns = [0, 1, 3, 4, 7]
        for (i, m) in machines.enumerated() {
            let p = MachineProfile.decide(memoryBytes: m.bytes, accelerator: m.accelerator, fastThreads: m.threads)
            print("\(m.name), \(m.accelerator.rawValue), \(m.threads) fast threads -> \(p.kind.rawValue), \(p.memoryGB) GB, \(p.fastThreads) threads")
            if columns.contains(i) { shown.append(p) }
        }
        let policies = shown.map { ModelPolicy($0) }
        print("line\t" + shown.map { "\($0.kind.rawValue) (\($0.fastThreads) threads)" }.joined(separator: "\t"))
        for (i, line) in (policies.first?.lines ?? []).enumerated() {
            print("\(line.name)\t" + policies.map { $0.lines[i].value }.joined(separator: "\t"))
        }
        let switched = policies[0].overridden(by: ["LONGYAN_PRIME": "1", "LONGYAN_THREADS": "3", "LONGYAN_THREADS_BATCH": "5", "LONGYAN_IDLE_UNLOAD": "0"])
        print("switches on \(shown[0].kind.rawValue): " + zip(policies[0].lines, switched.lines).filter { $0.value != $1.value }
            .map { "\($1.name) \($1.value)" }.joined(separator: ", "))

        // The text cleaning every card goes through (TextNormalizerCheck.swift), on this platform's Unicode tables.
        let cleaning = TextNormalizerCheck.run(readings: dict.readings(of:))
        print("\n# text cleaning")
        print("checks \(cleaning.report.filter { $0.hasPrefix("ok") }.count) ok, \(cleaning.failures) failed")
        for line in cleaning.report where line.hasPrefix("FAIL") { print(line) }

        // Surnames (Names.swift): the selected character, as a phrase row or a click gets it, and
        // the surname reading the card shows, or - for an ordinary use. No model.
        print("\n# names")
        var nameFailures = 0
        let nameCases = NameCases.all
        for (raw, want) in nameCases {
            var chars: [Character] = [], lo = 0, hi = 0
            for c in raw { if c == "【" { lo = chars.count } else if c == "】" { hi = chars.count } else { chars.append(c) } }
            let entry = GrammarWords.entry(String(chars[lo..<hi]), in: chars, at: lo)
            let ok = (entry?.reading ?? "-") == want
            if !ok { nameFailures += 1; print("FAIL \(raw) -> \(entry?.summary ?? "-"), want \(want)") }
        }
        let names = nameCases.filter { $0.1 != "-" }.count
        print("names: \(nameCases.count - nameFailures) ok, \(nameFailures) failed (\(names) surnames, \(nameCases.count - names) ordinary)")

        // Counting words' usage notes ("after": "count") show only right after a number or 这/那/每 …,
        // with the note's own sense shown: 一张纸 yes, 张伟 and 张开 no.
        let countCases: [(String, Bool)] = [
            ("一【张】纸", true), ("两【张】票", true), ("这【张】照片", true), ("每【张】都要签字", true), ("3【张】图", true),
            ("昨天【张】伟请我吃饭。", false), ("他【张】开嘴。", false), ("【张】经理来了。", false), ("一小【张】纸", false),
            ("三【个】人", true), ("这【个】", true), ("他【个】子很高。", false), ("一【只】猫", true), ("【只】见他走来。", false),
            ("一【条】鱼", true), ("【条】件很好。", false), ("几【位】？", true), ("【位】于北京。", false),
            ("一【本】书", true), ("【本】来就是这样。", false), ("一【件】衣服", true), ("【件】数不多。", false),
            ("下【次】再来", true), ("【次】日早上。", false), ("再说一【遍】", true), ("【遍】地都是。", false),
            ("我去一【趟】银行。", true), ("【趟】过小河。", false),
        ]
        var countFailures = 0
        for (raw, want) in countCases {
            var chars: [Character] = [], lo = 0, hi = 0
            for c in raw { if c == "【" { lo = chars.count } else if c == "】" { hi = chars.count } else { chars.append(c) } }
            let word = String(chars[lo..<hi]), senses = dict.senses(for: word)
            let note = UsageNotes.shared.first { $0.word == word && $0.after == "count" }
            let sense = senses.first { s in note.map { $0.fits(s) } ?? false }
            let shown = UsageNotes.note(word, sense: sense, senses: senses, in: chars, at: lo) != nil
            if note == nil || shown != want { countFailures += 1; print("FAIL \(raw) -> \(shown ? "shown" : "none")") }
        }
        print("counting notes: \(countCases.count - countFailures) ok, \(countFailures) failed")
    }

    /// FNV-1a, a piece at a time.
    struct FNV {
        var h: UInt64 = 0xcbf29ce484222325
        mutating func add(_ s: String) { for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 } }
        var hex: String { String(h, radix: 16) }
    }

    /// FNV-1a over the UTF-8 bytes: the same on every platform, and needs no library.
    static func fnv1a(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}

/// FOR THIS CHECK ONLY: each Chinese character is a word, everything else is left out.
struct OneCharacterBreaker: WordBreaker {
    func script(of text: String) -> ChineseScript { .simplified }
    func words(in text: String, script: ChineseScript) -> [Range<String.Index>] {
        text.indices.filter { isCJK(text[$0]) }.map { $0..<text.index(after: $0) }
    }
}
