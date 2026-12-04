Longyan Reader 1.1 for Windows splits words better, does less work for long selections, and no longer lets a stuck reading model hold up a card.

**New**

- 89 short Usage notes on very common words, such as 就, 才, 把 and 会: how the word is used, with examples, under the meaning. Notes for counting words such as 张 and 个 show only where something is being counted, as in 一张纸.
- After 姓, a common surname is shown as one, with its reading: 他姓王, 我姓单 (Shàn).

**Better**

- A word with only one meaning opens without waiting for the reading model.
- A long selection asks the reading model only about the rows its card shows. A 400-character selection makes about 4 requests where it made about 22.
- Clicking a word opens the same word the phrase card lists. Before, the two could split a sentence differently.
- Words are split right more often: 十|分钟, 这|时候, 我|等一下, 小|姑娘, 有|加拿大, 从这本小说中|学到 (not 中学, middle school), and words with letters in them such as U盘 and B站.
- Text with invisible characters, spaces between the characters (some PDFs), or pinyin written after each character or word is read as plain Chinese. Names written in pinyin, such as Lǐ Míng, stay.
- A card's work starts when the pointer reaches the eye, or when you click it or press Ctrl+Alt+L, not as soon as you select. Text you select only to copy no longer starts one.
- The reading model runs at low priority, so other programs come first while a card is made.
- Cards say when the text looks like Japanese or written Cantonese.
- The tray's top line says what's wrong when something is, such as the reading model not being downloaded.
- Listen no longer says a character with more than one reading on its own. It says the word the character is part of (好学, 了解), or else the clause around it (他得了感冒).
- A word that came without its sentence shows its meanings in dictionary order, with no line under them.

**Fixed**

- A reading model that stops answering no longer leaves a card waiting: after two minutes with no answer the card stops asking and says the model didn't answer.
- Cards no longer show an error's raw text.
- A translation of part of a sentence could stop after a few words ("this was his"). It is now done again on its own.
- A long "Part of" line no longer runs into its arrow, and its "…" shows on a dark card.
- 的 and 了 inside a word are read as that word reads them: 了解 (liǎo), 目的 (dì), 的确 (dí). Before, the card showed de or le.
- 得 is read děi in more of the places where it means "have to", on word cards and phrase cards: 我还得等, 我得走了, 老师得去开会.
- 明天见, 再见 and similar words have their "see you" meaning back.
- A character's vulgar meaning (日, 靠, 干) is no longer picked.
- A % or currency sign at the edge of a selection is kept, and so is a minus sign before a number at its start (1.5%, ¥299, −5℃).

**Privacy**

- The app now keeps a count of lookups on your PC, for troubleshooting: for each lookup the day, the app, how the text was read, how the card was made and what it showed (kinds and counts, never words), and how long each step took. It also counts how often the eye appeared, stayed, was clicked or went unused. Never the text. It is in the `Trace` folder beside your history, is never sent or added to a report, and clearing history deletes it. With history off it counts nothing. The [privacy page](https://longyan.app/privacy.html) has the details.

**Which file**

- `LongyanReader-Setup-1.1.0-x64.exe` for most PCs.
- `LongyanReader-Setup-1.1.0-arm64.exe` for Snapdragon and other Windows on Arm PCs.

The Microsoft Store version is updated by the Store.
