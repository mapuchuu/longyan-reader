Longyan Reader 1.1 for Windows splits words better, does less work for long selections, and no longer lets a stuck reading model hold up a card.

**New**

- 89 short Usage notes on very common words, such as 就, 才, 把 and 会: how the word is used, with examples, under the meaning. Notes for counting words such as 张 and 个 show only where something is being counted.
- After 姓, a character is shown as a surname with the surname's reading: 他姓王, 我姓单 (Shàn).

**Better**

- A word with only one meaning opens without waiting for the reading model.
- A long selection asks the reading model only about the rows its card shows. A 400-character selection makes 3 requests where it made about 21.
- Clicking a word opens the same word the phrase card lists. Before, the two could split a sentence differently.
- Words are split right more often: 十|分钟, 这|时候, 我|等一下, 小|姑娘, and words with letters in them such as U盘 and B站.
- Text with invisible characters, spaces between the characters (some PDFs), or pinyin written after each character or word is read as plain Chinese. Names written in pinyin, such as Lǐ Míng, stay.

**Fixed**

- A reading model that stops answering no longer leaves a card waiting: after two minutes with no answer the card stops asking and says the model didn't answer.
- Cards no longer show an error's raw text. A card without a picked meaning says why in plain words.

**Privacy**

- The app now keeps a count of lookups on your PC, for troubleshooting: for each lookup the day, the app, how the text was read, how many characters and meanings, whether a note showed, and how long it took. It also counts how often the eye appeared, stayed and was clicked. Never the text. It is in the `Trace` folder beside your history, is never sent or added to a report, and clearing history deletes it. With history off it counts nothing. The [privacy page](https://longyan.app/privacy.html) has the details.

**Which file**

- `LongyanReader-Setup-1.1.0-x64.exe` for most PCs.
- `LongyanReader-Setup-1.1.0-arm64.exe` for Snapdragon and other Windows on Arm PCs.

The Microsoft Store version is updated by the Store.
