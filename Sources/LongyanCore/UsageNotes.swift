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
    package let after: String?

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
            entry = fitting
        } else {
            guard entries.count == 1, let only = entries.first, only.only == nil, !senses.isEmpty,
                  senses.allSatisfy({ $0.pinyin == only.pinyin }),
                  !senses.contains(where: { NotesStore.note(word, $0) != nil }) else { return nil }
            entry = only
        }
        if entry.after == "count", !(passage.map { counts($0, word: word, at: index) } ?? false) { return nil }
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
