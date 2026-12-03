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
            // context holds, it is the only one that may show; where it doesn't, it never shows.
            let timed = entries.filter { $0.after == "time" && $0.pinyin == fitting.pinyin }
            if !timed.isEmpty, passage.map({ followsTime($0, at: index) }) == true {
                guard let t = timed.first(where: { $0.fits(sense) }) else { return nil }
                entry = t
            } else {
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
    /// Time words: 今天就走, 现在就去. Not 马上 or 立刻, after which 就 is "right away", not "already".
    static let timeWords = ["今天", "明天", "昨天", "早上", "上午", "中午", "下午", "晚上", "刚才", "剛才", "现在", "現在",
                            "一会儿", "一會兒", "一会", "一會"]

    /// Whether the word at `index` comes straight after a time or an amount, with nothing between:
    /// a number (digits or Chinese, with 两/几/半, then optionally 多/来/余), optionally 个, then a
    /// unit from `timeUnits` (with 钱 allowed after 块/元/毛, and spaces allowed between the
    /// number and the unit): 六点, 6 点, 十多分钟, 两个小时, 一个半小时, 十块钱, 三天; or a word
    /// from `timeWords`. Not 这个, 那天 or 马上, and not 一点 after 早 晚 快 慢 多 少 好 大 小 有
    /// (早一点就好了, 快一点就行: there 一点 is "a bit", not one o'clock).
    package static func followsTime(_ passage: [Character], at index: Int) -> Bool {
        guard index > 0, index <= passage.count else { return false }
        let before = String(passage[..<index])
        if timeWords.contains(where: { before.hasSuffix($0) }) { return true }
        var k = index
        func at(_ i: Int) -> Character? { passage.indices.contains(i) ? passage[i] : nil }
        if let c = at(k - 1), c == "钱" || c == "錢", let u = at(k - 2), "块塊元毛".contains(u) { k -= 1 }
        guard let unit = timeUnits.first(where: { u in k >= u.count && String(passage[(k - u.count)..<k]) == u }) else { return false }
        k -= unit.count
        let dian = unit == "点" || unit == "點"
        // 一个半小时: 半 after 个 belongs to the number; 两个小时: 个 between number and unit.
        if unit != "个" && unit != "個", let c = at(k - 1), c == "个" || c == "個" || (c == "半" && (at(k - 2) == "个" || at(k - 2) == "個")) {
            k -= c == "半" ? 2 : 1
        }
        while at(k - 1) == " " { k -= 1 }
        while let c = at(k - 1), timeNumberTails.contains(c) { k -= 1 }
        guard let c = at(k - 1), timeNumerals.contains(c) else { return false }
        // 一点 right after a describing word is "a bit" (早一点, 快一点), not one o'clock. Only 一点:
        // 今晚八点就 is still a time.
        if dian, c == "一", let d = at(k - 2), "早晚快慢多少好大小有".contains(d) { return false }
        return true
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
