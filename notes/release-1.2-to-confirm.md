<!-- Not release notes. The checks still owed before the notes beside this file may ship; kept apart so release.sh can't publish them. -->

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

**Better (added 2026-12-03)**
- In Preview, a word that appears more than once on the page comes with the sentence it was selected in. Before, the card could read a different sentence that had the same word.
  - Confirm: in Preview, select a common word (他们, 没有) that is on the page two or three times, in its second or third place; `--read-app com.apple.Preview eye` says "copy 2 of 3" and the card's meaning fits that sentence. Checked so far only against the page structure offline (1,435 of 1,435 placed) and by stand-ins; never with a real selection of a repeated word, and never through the paragraph under the pointer.
- In Preview, a selection whose page has scrolled just out of view still comes with its sentence (four characters or more, and the only copy within three pages).
  - Confirm: select a clause, scroll one page on, press ⌃⌥L. Seen once live through `--read-app`.
