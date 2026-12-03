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

    /// Whether the note is about this sense.
    func fits(_ sense: Sense) -> Bool {
        sense.pinyin == pinyin && (only.map { parts in parts.contains { sense.gloss.localizedCaseInsensitiveContains($0) } } ?? true)
    }
}

package enum UsageNotes {
    package static let shared: [String: UsageNote] = {
        let url = Bundle.main.url(forResource: "usage-notes", withExtension: "json")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/usage-notes.json")
        guard let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode([UsageNote].self, from: data) else { return [:] }
        return Dictionary(notes.map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
    }()

    /// The usage note for `word` with `sense` shown, or nil. `sense` is nil while the pick is
    /// pending (or when no sense is picked); `senses` are the word's candidates.
    ///
    /// A sense note always wins: none shows beside one. While pending, a note shows only when it
    /// can't turn out wrong: the word has the note's reading alone, the note isn't limited to
    /// some senses, and no candidate has a sense note that the pick could bring in.
    package static func note(_ word: String, sense: Sense?, senses: [Sense]) -> StoredNote? {
        guard let entry = shared[word] ?? shared[headword(word)] else { return nil }
        if let sense {
            guard NotesStore.note(word, sense) == nil, entry.fits(sense) else { return nil }
        } else {
            guard entry.only == nil, !senses.isEmpty, senses.allSatisfy({ $0.pinyin == entry.pinyin }),
                  !senses.contains(where: { NotesStore.note(word, $0) != nil }) else { return nil }
        }
        return StoredNote(word: entry.word, pinyin: entry.pinyin, gloss: sense?.gloss ?? "", tag: StoredNote.usageTag, note: entry.note)
    }

    /// Notes are written under the simplified form; traditional text (兩) finds them through it.
    static func headword(_ word: String) -> String {
        guard word.contains(where: isCJK), let dict = CEDict.current else { return word }
        return dict.simplified(word)
    }
}

/// The note a card shows for a word: the sense's own note, else a usage note.
package enum CardNote {
    package static func note(_ word: String, sense: Sense?, senses: [Sense]) -> StoredNote? {
        sense.flatMap { NotesStore.note(word, $0) } ?? UsageNotes.note(word, sense: sense, senses: senses)
    }
}
