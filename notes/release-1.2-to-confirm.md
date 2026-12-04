<!-- Not release notes. The checks still owed before a line may go into the notes beside this file; kept apart so release.sh can't publish them. Reconciled 2026-12-04 against the code at 4ab228a. -->

## TO CONFIRM (delete this file at release)

The features below ship in 1.2 either way. A line goes into the notes only after its check.

**Moved into the notes on 12-04**
- Services menu item: seen working in the macOS 27 VM (builds 735 and 743). Still unseen on macOS 26 and in Chrome.
- Chromium sentences, reworded to what was measured: live Chrome 211 of 212, links 20 of 20, bold 3 of 3.

**Dropped**
- "When Accessibility is off, the first selection opens a window": not in the build. The hook was removed in 1042ade; `selectionWithoutAccess` has no caller.

**Still out of the notes**
- Opening the app again from Finder, Spotlight or the Dock shows a small window that says it's running and where its menu is. (README says this already.)
  - Check: with the app running, open it again from Spotlight; one window, one process. Ten seconds, owner's eyes.
- In apps that give text only by copying (Anki, WeChat, Kindle, Telegram, LINE), the eye appears from the first selection.
  - Check: drag over Chinese in Anki (installed here); the eye appears and a click gives a card. The other four aren't installed and their identifiers are unchecked. If the list fails, these apps get no eye until ⌃⌥L has worked there once; 1.1.1 showed it.
- On a Mac with 8 GB of memory, the reading model lets go of its memory after two idle minutes. (README says this already.)
  - Check: needs a Mac with less than 16 GB. Not possible here.
- In Preview, a word that appears more than once on the page comes with the sentence it was selected in.
  - Check: select a common word (他们, 没有) at its second or third place on a page; the card's meaning fits that sentence. Five minutes, owner.
- In Preview, a selection whose page has scrolled just out of view still comes with its sentence.
  - Check: select a clause, scroll one page on, press ⌃⌥L. Seen once through `--read-app`, never with the shortcut.

**In the notes but resting on old or no sightings**
- Preview with two pages in view; the Finder file drag; the "hái hái" fix; the menu lines for Accessibility off, downloading and low memory; work stopping when the eye isn't clicked or a card closes; the macOS 27 setup wording on a fresh account. Details in the scope folder, reports 44 and 46.
