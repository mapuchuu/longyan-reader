Longyan Reader 1.2 does less work you didn't ask for, splits words better, and says plainly when something is wrong.

**New**

- Cards say when the text looks like Japanese or written Cantonese. A Japanese word's card shows the dictionary's meanings in order, without picking one as if the text were Chinese. A Cantonese card still picks a meaning and says the pinyin is Mandarin.
- The menu's top line says what's wrong when something is: Accessibility off, the reading model not downloaded or still downloading, not enough memory for it. When all is well, the menu starts with how to look something up. The Dictionary and Reading model lines are gone.

**Better**

- A word with only one meaning opens without waiting for the reading model.
- Work started for a selection stops if you don't click the eye, and when you close a card (a pinned card keeps going). A selection the app can't read no longer loads the reading model.
- A long selection asks the reading model only about the rows its card shows. A 400-character selection makes 3 requests where it made about 21.
- Clicking a word opens the same word the phrase card lists. Before, the two could split a sentence differently.
- Words are split right more often: 十|分钟, 这|时候, 我|等一下, 小|姑娘, and words with letters in them such as U盘 and B站.
- Text with invisible characters, spaces between the characters (some PDFs), or pinyin written after each character or word is read as plain Chinese. Names written in pinyin, such as Lǐ Míng, stay.
- When a word comes without its sentence, the card says why: the app gave only the word, or there was no sentence around it.
- The eye no longer appears for a drag that selects no text, such as files in Finder. The app no longer sends ⌘C to games, virtual machines or Screen Sharing, where it isn't copy.

**Fixed**

- A reading model that stops answering no longer leaves a card waiting: after 20 seconds with no answer the card stops asking and says the model didn't answer.
- Cards no longer show an error's raw text.
- The hint after ⌃⌥L with nothing selected no longer suggests pointing at a word, which doesn't work in web pages.

**Privacy**

- The app now keeps a count of lookups on your Mac, for troubleshooting: for each lookup the day, the app, how the text was read, how many characters and meanings, and how long it took. Never the text. It is never sent, clearing history deletes it, and with history off it counts nothing. It also remembers the names of apps where it had to copy to read your selection, so the eye can appear there. The [privacy page](https://longyan.app/privacy.html) has the details.

---

## TO CONFIRM BEFORE RELEASE (delete this section before running release.sh)

Nothing here ships until it is checked and moved up, or deleted. Each item: the line as it would read, then what would confirm it.

**New**
- Look Up in Longyan in the Services menu: select Chinese in any app, right-click, and choose it under Services.
  - Confirm: in a release-signed build, right-click a selection in TextEdit, Safari and Chrome; the item is there and opens a card with the sentence (TextEdit) or the word alone. Report 25: never tried from a real menu (the test build had no Accessibility).
- Opening the app again from Finder, Spotlight or the Dock shows a small window that says it's running and where its menu is.
  - Confirm: with the app running, open it again from Finder and from Spotlight; one window, one process. Report 25 saw one process but couldn't tell this window from the welcome window.

**Better**
- In Chrome, Discord and other Chromium apps, a word comes with its whole sentence far more often, so the card can pick its meaning.
  - Confirm: `--read-app com.google.Chrome eye` on a zh.wikipedia page on a normal desktop Space, and `LONGYAN_READ_CHECK_PART=inline:com.google.Chrome --read-check` (target 250 of 275 from report 07). Report 26: Chrome had no page tree off-Space; unmeasured.
- In apps that give text only by copying (Anki, WeChat, Kindle, Telegram, LINE), the eye appears from the first selection. Before, it appeared there only after ⌃⌥L had worked once.
  - Confirm: drag over Chinese in each with the release build; the eye appears and a click gives a card. Anki's identifier was read from its Info.plist here; the other four are their published identifiers, and none of them is installed on the developer's Mac. No eye has been seen in any of them.
- On a Mac with 8 GB of memory, the reading model lets go of its memory after two idle minutes, and sooner when macOS says memory is short.
  - Confirm: on a real 8 GB Mac, `--status` says gpuTight; with the app idle 2 minutes the footprint drops by about 2.5 GB; `sudo memory_pressure -S -l warn` with the model unused 20 s unloads it. Never run on an 8 GB Mac.
- When Accessibility is off, the first selection that would have had an eye opens a window that says so, once per launch.
  - Confirm: hands-on with Accessibility switched off for a test build.

Also before release: bump `version` in scripts/build-app.sh (it says 1.1.1); run the full scripts/evals.sh on the release head; the update test from 1.1.1.
