import Foundation

/// A hand-written line on how a very common word is used (usage-notes.json): 就, 才, 过, 会 …,
/// which the notes batch skips because they are particles or single characters. Shown on the
/// card like a sense note, titled "Usage". Never given to the model and never used to break a
/// tie between senses: only `NotesStore` does either.
package struct UsageNote: Codable {
    package let word: String
    /// The dictionary reading the note is about: "jiu4".
    package let pinyin: String
    package let note: String
    /// Parts of a gloss: when given, the note fits only a sense whose gloss contains one, so
    /// 会's "can / will" note never shows on "meeting".
    package let only: [String]?
    /// "count": a note about counting (张's "Counts flat things"), shown only where the word counts
    /// something (`UsageNotes.counts`): 一张纸, 这张, 下次, 100 个, 一条条, 一小张; not 张伟 or 张开.
    /// "time": shown only right after a time or an amount (`UsageNotes.followsTime`): 他六点就来了,
    /// 十块钱就够了; where it shows, the word's other notes with the same reading don't.
    package let after: String?

    /// Whether the note's context, if it has one, holds for the word at `index` in `passage`.
    func holds(in passage: [Character]?, at index: Int, word: String) -> Bool {
        switch after {
        case nil: return true
        case "count": return passage.map { UsageNotes.counts($0, word: word, at: index) } ?? false
        case "time": return passage.map { UsageNotes.followsTime($0, at: index) } ?? false
        default: return false
        }
    }

    /// Whether the note is about this sense.
    package func fits(_ sense: Sense) -> Bool {
        sense.pinyin == pinyin && (only.map { parts in parts.contains { sense.gloss.localizedCaseInsensitiveContains($0) } } ?? true)
    }
}

package enum UsageNotes {
    /// Every note, in file order. A word can have more than one, each for its own reading or
    /// senses (只: zhī the counter, zhǐ "only").
    package static let shared: [UsageNote] = {
        let url = Bundle.main.url(forResource: "usage-notes", withExtension: "json")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/usage-notes.json")
        guard let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode([UsageNote].self, from: data) else { return [] }
        return notes
    }()
    static let byWord: [String: [UsageNote]] = Dictionary(grouping: shared, by: \.word)

    /// The usage note for `word` with `sense` shown, or nil. `sense` is nil while the pick is
    /// pending (or when no sense is picked); `senses` are the word's candidates.
    ///
    /// A sense note always wins: none shows beside one. While pending, a note shows only when it
    /// can't turn out wrong: the word has the note's reading alone, the note isn't limited to
    /// some senses, the word has no other note, and no candidate has a sense note that the pick
    /// could bring in. `passage` and `index` (where the word starts) are the sentence, for the notes
    /// shown only where the word counts; with no passage, or nothing before the word in it (the
    /// selection came with no text around it), those notes don't show.
    package static func note(_ word: String, sense: Sense?, senses: [Sense], in passage: [Character]? = nil, at index: Int = 0) -> StoredNote? {
        guard let entries = byWord[word] ?? byWord[headword(word)] else { return nil }
        let entry: UsageNote
        if let sense {
            guard NotesStore.note(word, sense) == nil, let fitting = entries.first(where: { $0.fits(sense) }) else { return nil }
            // 就 has two notes: after a time or amount (他六点就来了), and otherwise. Where the first's
            // context holds, it is the only one that may show; where it doesn't, it never shows, and near a
            // number or time (`nearTime`) neither does the other.
            let timed = entries.filter { $0.after == "time" && $0.pinyin == fitting.pinyin }
            if !timed.isEmpty, passage.map({ followsTime($0, at: index) }) == true {
                guard let t = timed.first(where: { $0.fits(sense) }) else { return nil }
                entry = t
            } else {
                // Near a number or a time but not right after one (三个人就, 差一点就): neither note is sure.
                if !timed.isEmpty, passage.map({ nearTime($0, at: index) }) == true { return nil }
                guard let plain = entries.first(where: { $0.fits(sense) && $0.after != "time" }) else { return nil }
                entry = plain
            }
        } else {
            guard entries.count == 1, let only = entries.first, only.only == nil, !senses.isEmpty,
                  senses.allSatisfy({ $0.pinyin == only.pinyin }),
                  !senses.contains(where: { NotesStore.note(word, $0) != nil }) else { return nil }
            entry = only
        }
        if !entry.holds(in: passage, at: index, word: word) { return nil }
        return StoredNote(word: entry.word, pinyin: entry.pinyin, gloss: sense?.gloss ?? "", tag: StoredNote.usageTag, note: entry.note)
    }

    /// Numbers, and words that end a number or an amount (十来, 十余, 无数, 整).
    static let numbers = Set("0123456789０１２３４５６７８９〇零一二两兩三四五六七八九十百千万萬亿億几幾半多整来來余餘数數")
    /// Words that point at what is counted: 这张, 哪件, 每次, 上次, 下次.
    static let pointers = Set("这這那哪每某上下")

    /// Whether `word` at `index` counts something: right after a number or a pointer (三个, 这张,
    /// 十来个, 无数次, 第三次), after 多少/这么/那么/若干, after a number and a space (100 个), after a
    /// number and 小 or 大 (一小张, 一大本), or after itself in a repeat (一条条, 一次次).
    package static func counts(_ passage: [Character], word: String, at index: Int) -> Bool {
        func at(_ k: Int) -> Character? { passage.indices.contains(k) ? passage[k] : nil }
        guard let before = at(index - 1) else { return false }
        if numbers.contains(before) || pointers.contains(before) { return true }
        if let two = at(index - 2), ["多少", "这么", "那么", "若干", "這麼", "那麼"].contains(String([two, before])) { return true }
        if before == " " || "小大".contains(before), let two = at(index - 2), numbers.contains(two) { return true }
        return word.count == 1 && String(before) == word && at(index - 2).map { numbers.contains($0) || pointers.contains($0) } == true
    }

    /// Numerals that start a time or an amount (〇 to 万, 两, 几, 半), and words that may follow one
    /// inside it (十多, 十来, 十余).
    static let timeNumerals = Set("0123456789０１２３４５６７８９〇零一二两兩三四五六七八九十百千万萬亿億几幾半")
    static let timeNumberTails = Set("多来來余餘")
    /// Units that close a time or an amount, longest first: 六点, 十分钟, 两个小时, 三天, 十块钱.
    static let timeUnits = ["点钟", "點鐘", "分钟", "分鐘", "小时", "小時", "星期", "公里", "点", "點", "分", "秒", "天", "日", "号", "號",
                            "周", "週", "月", "年", "岁", "歲", "块", "塊", "元", "毛", "个", "個", "次", "遍", "米", "里", "斤", "页", "頁"]
    /// What may close a time after its unit: 两点半, 十点多, 三点一刻, 八点整, 五块多.
    static let timeEnds = ["一刻", "半", "多", "整"]
    /// Time words: 今天就走, 现在就去, 星期一就. Not 马上 or 立刻, after which 就 is "right away",
    /// not "already".
    static let timeWords: [String] = ["今天", "明天", "昨天", "前天", "后天", "後天", "今晚", "今早", "今年", "去年", "明年",
                                      "早上", "上午", "中午", "下午", "晚上", "刚才", "剛才", "现在", "現在", "周末", "週末",
                                      "一会儿", "一會兒", "一会", "一會"]
        + ["星期", "礼拜", "禮拜", "周", "週"].flatMap { day in "一二三四五六日天".map { day + String($0) } }
    /// Ends a clause: nothing before one of these counts as near 就.
    static let clauseEnds = Set("，。！？；：、,.!?;:\n")
    /// After 一, these make it a number (一点, 一会儿, 一下, 一个月, 一眼); any other character
    /// after 一 is a verb, as in 一看就懂 and 一到家就睡.
    static let afterOne = Set("0123456789〇零一二两兩三四五六七八九十百千万萬几幾半点點会會下些个個次遍眼口声聲步天年月日周週号號分秒刻块塊元毛米里斤页頁小星公")

    /// Whether the word at `index` comes straight after a time or an amount, with nothing between:
    /// a number (digits or Chinese, with 两/几/半, then optionally 多/来/余), optionally 个 (or 个半,
    /// 个多), then a unit from `timeUnits`, then optionally 半/多/整/一刻 or (after 块/元/毛/多) 钱,
    /// with spaces allowed between the number and the unit: 六点, 6 点, 两点半, 十点多, 三点一刻,
    /// 十多分钟, 两个多小时, 一个半小时, 十块钱, 五块多; or a word from `timeWords` (今晚, 去年, 星期一).
    /// Not 这个, 那天 or 马上; not 一点 after 差 早 晚 快 慢 多 少 好 大 小 有 (差一点就, 早一点就好了:
    /// there 一点 is "a bit"), nor 一点 opening its clause (一点就通); not when 一到 comes right before the time (一到五点就下班, "as soon as").
    package static func followsTime(_ passage: [Character], at index: Int) -> Bool {
        guard index > 0, index <= passage.count else { return false }
        func at(_ i: Int) -> Character? { passage.indices.contains(i) ? passage[i] : nil }
        func ends(_ k: Int, with s: String) -> Bool { k >= s.count && String(passage[(k - s.count)..<k]) == s }
        func afterYiDao(_ k: Int) -> Bool { ends(k, with: "一到") }
        if let w = timeWords.first(where: { ends(index, with: $0) }) { return !afterYiDao(index - w.count) }
        var k = index
        if let c = at(k - 1), c == "钱" || c == "錢", let u = at(k - 2), "块塊元毛多".contains(u) { k -= 1 }
        if let e = timeEnds.first(where: { ends(k, with: $0) }), timeUnits.contains(where: { ends(k - e.count, with: $0) }) { k -= e.count }
        guard let unit = timeUnits.first(where: { ends(k, with: $0) }) else { return false }
        k -= unit.count
        let dian = unit == "点" || unit == "點"
        if unit != "个" && unit != "個" {
            // 两个小时, 一个半小时, 三个多月: 个 (with 半 or 多) between the number and the unit.
            if let c = at(k - 1), "半多".contains(c), let g = at(k - 2), g == "个" || g == "個" { k -= 2 }
            else if let c = at(k - 1), c == "个" || c == "個" { k -= 1 }
        }
        while at(k - 1) == " " { k -= 1 }
        while let c = at(k - 1), timeNumberTails.contains(c) { k -= 1 }
        guard let c = at(k - 1), timeNumerals.contains(c) else { return false }
        // 一点 after a describing word, or opening its clause (一点就通), may be "a bit": not sure enough.
        if dian, c == "一", at(k - 2).map({ "差早晚快慢多少好大小有".contains($0) || clauseEnds.contains($0) }) ?? true { return false }
        var start = k - 1
        while let d = at(start - 1), timeNumerals.contains(d) { start -= 1 }
        return !afterYiDao(start)
    }

    /// Broader than `followsTime`, used only to hold back 就's other note: a number or a time word
    /// in the six characters before the word, within its clause (三个人就够了, 差一点就迟到了, 看一眼就走).
    /// An 一 followed by a verb doesn't count (一看就懂, 一到家就睡: "as soon as"); 一 counts as a
    /// number when the next character is in `afterOne` (一点, 一会儿, 一下, 一眼).
    package static func nearTime(_ passage: [Character], at index: Int) -> Bool {
        guard index > 0, index <= passage.count else { return false }
        var lo = index
        while lo > 0, index - lo < 6, !clauseEnds.contains(passage[lo - 1]) { lo -= 1 }
        let window = String(passage[lo..<index])
        if timeWords.contains(where: { window.contains($0) }) { return true }
        for i in lo..<index where timeNumerals.contains(passage[i]) {
            if passage[i] == "一", i + 1 < passage.count, !afterOne.contains(passage[i + 1]) { continue }
            return true
        }
        return false
    }

    /// Notes are written under the simplified form; traditional text (兩) finds them through it.
    static func headword(_ word: String) -> String {
        guard word.contains(where: isCJK), let dict = CEDict.current else { return word }
        return dict.simplified(word)
    }
}

/// The note a card shows for a word: the sense's own note, else a usage note.
package enum CardNote {
    package static func note(_ word: String, sense: Sense?, senses: [Sense], in passage: [Character]? = nil, at index: Int = 0) -> StoredNote? {
        sense.flatMap { NotesStore.note(word, $0) } ?? UsageNotes.note(word, sense: sense, senses: senses, in: passage, at: index)
    }
}
