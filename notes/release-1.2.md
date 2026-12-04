Longyan Reader 1.2 does less work you didn't ask for, splits words better, and says plainly when something is wrong.

**New**

- 89 short Usage notes on very common words, such as 就, 才, 把 and 会: how the word is used, with examples, under the meaning. Notes for counting words such as 张 and 个 show only where something is being counted, as in 一张纸.
- After 姓, a common surname is shown as one, with its reading: 他姓王, 我姓单 (Shàn).
- Cards say when the text looks like Japanese or written Cantonese. A Japanese word's card shows the dictionary's meanings in order, without picking one as if the text were Chinese. A Cantonese card still picks a meaning and says the pinyin is Mandarin.
- Look Up in Longyan in the Services menu: select Chinese in any app, right-click, and choose it under Services.
- The menu's top line says what's wrong when something is: Accessibility off, the reading model not downloaded or still downloading, not enough memory for it. When all is well, the menu starts with how to look something up. The Dictionary and Reading model lines are gone.

**Better**

- A word with only one meaning opens without waiting for the reading model.
- In Preview, a word in a PDF comes with its sentence when two pages are in view. Before, the app could look on the wrong page and give the word alone.
- Work started for a selection stops if you don't click the eye, and when you close a card (a pinned card keeps going). Showing the eye for a selection the app can't read no longer loads the reading model.
- A long selection asks the reading model only about the rows its card shows. A 400-character selection makes about 4 requests where it made about 22.
- Clicking a word opens the same word the phrase card lists. Before, the two could split a sentence differently.
- In Chrome, Discord and other Chromium apps, a word next to a link or in bold comes with its whole sentence, so the card can pick its meaning. Before, the sentence stopped at the link, and a linked or bold word came alone.
- Words are split right more often: 十|分钟, 这|时候, 我|等一下, 小|姑娘, 有|加拿大, 从这本小说中|学到 (not 中学, middle school), and words with letters in them such as U盘 and B站.
- Text with invisible characters, spaces between the characters (some PDFs), or pinyin written after each character or word is read as plain Chinese. Names written in pinyin, such as Lǐ Míng, stay.
- Listen says a word the way the card reads it when a character has more than one reading (得 as děi, 长 as zhǎng), in most sentences too.
- A word that came without its sentence shows its meanings in dictionary order, with no line under them.
- The eye no longer appears for a drag that selects no text, such as files in Finder. The app no longer sends ⌘C to most games, virtual machines or Screen Sharing, where it isn't copy.
- In an app that doesn't share what's selected, the eye now appears only where the app shows text under the pointer. If it doesn't appear, press ⌃⌥L: once that has worked in an app, the eye appears there.
- The setup steps also fit macOS 27: if Longyan Reader isn't in the list, click + and choose it.

**Fixed**

- A reading model that stops answering no longer leaves a card waiting: after 20 seconds with no answer the card stops asking and says the model didn't answer.
- Cards no longer show an error's raw text.
- 的 and 了 inside a word are read as that word reads them: 了解 (liǎo), 目的 (dì), 的确 (dí). Before, the card showed de or le.
- 得 is read děi in more of the places where it means "have to", on word cards and phrase cards: 我还得等, 我得走了, 老师得去开会.
- 明天见, 再见 and similar words have their "see you" meaning back.
- A character's vulgar meaning (日, 靠, 干) is no longer picked.
- A % or currency sign at the edge of a selection is kept, and so is a minus sign before a number at its start (1.5%, ¥299, −5℃).
- In Safari, the card opens the word that was selected when it is the first word of a list item or the last word on a line. Before, it could come with the bullet or lose its last character.
- After switching to another meaning, the pinyin at the top of a card could show a syllable twice (还是 as "hái hái").
- A long "Part of" line no longer runs off the card's edge.
- The hint after ⌃⌥L with nothing selected no longer suggests pointing at a word, which doesn't work in web pages.

**Privacy**

- The app now keeps a count of lookups on your Mac, for troubleshooting: for each lookup the day, the app, how the text was read, how the card was made and what it showed (kinds and counts, never words), and how long each step took. It also counts how often the eye appeared, stayed, was clicked or went unused. Never the text. It is never sent, clearing history deletes it, and with history off it counts nothing. It also remembers the identifiers of apps where it had to copy to read your selection, so the eye can appear there. The [privacy page](https://longyan.app/privacy.html) has the details.

**Updating by hand**

- If you download 1.2 and open it while an older copy is running, quit the older copy first. Updates through Check for Updates do this for you.
