Longyan Reader 1.1 for Windows splits words better, does less work for long selections, and no longer lets a stuck reading model hold up a card.

**New**

- 89 short Usage notes on very common words, such as 就, 才, 把 and 会: how the word is used, with examples, under the meaning. Notes for counting words such as 张 and 个 show only where something is being counted, as in 一张纸.
- After 姓, a common surname is shown as one, with its reading: 他姓王, 我姓单 (Shàn).

**Better**

- A word with only one meaning opens without waiting for the reading model.
- A long selection asks the reading model only about the rows its card shows. A 400-character selection makes 3 requests where it made about 21.
- Clicking a word opens the same word the phrase card lists. Before, the two could split a sentence differently.
- Words are split right more often: 十|分钟, 这|时候, 我|等一下, 小|姑娘, 有|加拿大, 从这本小说中|学到 (not 中学, middle school), and words with letters in them such as U盘 and B站.
- Text with invisible characters, spaces between the characters (some PDFs), or pinyin written after each character or word is read as plain Chinese. Names written in pinyin, such as Lǐ Míng, stay.
- A word that came without its sentence shows its meanings in dictionary order, with no line under them.

**Fixed**

- A reading model that stops answering no longer leaves a card waiting: after two minutes with no answer the card stops asking and says the model didn't answer.
- Cards no longer show an error's raw text.
- A long "Part of" line no longer runs into its arrow, and its "…" shows on a dark card.
- 的 and 了 inside a word are read as that word reads them: 了解 (liǎo), 目的 (dì), 的确 (dí). Before, the card showed de or le.
- 得 is no longer read as the particle de where it can't be one, on word cards and phrase cards: 我还得等, 我得走了, 老师得去开会 (děi).
- 明天见, 再见 and similar words have their "see you" meaning back.
- A character's vulgar meaning (日, 靠, 干) is no longer picked. It's listed last.
- A % or currency sign at the edge of a selection is kept, and so is a minus sign before a number at its start (1.5%, ¥299, −5℃).

**Privacy**

- The app now keeps a count of lookups on your PC, for troubleshooting: for each lookup the day, the app, how the text was read, how many characters and meanings, whether a note showed, and how long it took. It also counts how often the eye appeared, stayed and was clicked. Never the text. It is in the `Trace` folder beside your history, is never sent or added to a report, and clearing history deletes it. With history off it counts nothing. The [privacy page](https://longyan.app/privacy.html) has the details.

**Which file**

- `LongyanReader-Setup-1.1.0-x64.exe` for most PCs.
- `LongyanReader-Setup-1.1.0-arm64.exe` for Snapdragon and other Windows on Arm PCs.

The Microsoft Store version is updated by the Store.
