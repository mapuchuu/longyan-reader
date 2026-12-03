<!-- Not release notes. The checks still owed before the notes beside this file may ship; kept apart so release.sh can't publish them. -->

## TO CONFIRM BEFORE RELEASE (delete this section before running windows-release)

Nothing here ships until it is checked and moved up, or deleted. None of the Windows-only code in this release has been compiled yet: CI builds only branches named `win/**`, and report 27 (the Windows numbers after the changes) doesn't exist yet. Each item: the line as it would read, then what would confirm it.

**First, for every line above and below**
- The C# builds and the bridge check passes in CI.
  - Confirm: push release-1.2 to a `win/` branch; `windows.yml` green on x64 and arm64, with the bridge check the same as the Mac's.

**Better**
- Listen on a card for a character with more than one reading and no longer word around it (的, 了, 得, 行) now reads the whole clause, not the character alone (shared core, r12/speech). Never heard on Windows.
  - Confirm: in the VM, 他得了感冒 → click 了 → Listen: the clause is read, and 了 is heard as le.
- A card's work starts when the pointer reaches the eye, or when you click it or press Ctrl+Alt+L, not as soon as you select. Text you select only to copy no longer starts one. (The model still starts loading when the eye appears.)
  - Confirm: in the VM, select text and move away without touching the eye; the log shows no model request (the Mac's `--card-work` check on the PC settings: 1 request before, 0 now).
- The reading model runs at low priority, so other programs come first while a card is made.
  - Confirm: Task Manager shows the model's threads below normal during a card; report 27's before/after with another program busy (report 16: other work ran 2.4 times its time at normal priority, 1.2 times below it).
- Translations inside a sentence start sooner.
  - Confirm: report 27's numbers on the CI runners against report 21's. Mac measurement on the PC settings: 54 new tokens per translation where there were 142, same answers. No seconds until report 27.
- The tray's top line says what's wrong when something is, such as the reading model still downloading. Settings and the welcome window say it in the same words.
  - Confirm: in the VM, start a download and open the tray menu; turn the shortcut over to another app and open Settings.
- Cards say when the text looks like Japanese or written Cantonese.
  - Confirm: in the VM, look up a Japanese sentence and a Cantonese one (the lines from report 26) and see the line on both cards.
- When a word comes without its sentence, the card says why.
  - Confirm: in the VM, a word in an app that gives only the selection (copied) and a one-word chat message.
- Listen reads a character in its word when the character alone would be read another way.
  - Confirm: in the VM, Listen on 行 in 银行 and on 好 in 好学.
- The app finds the selection under the mouse when the focused element has none.
  - Confirm: in the VM, a selection in an app where the focus stays elsewhere (report 16's list).

**Privacy**
- The count of lookups is written at all on Windows.
  - Confirm: in the VM, two lookups, then `%LOCALAPPDATA%\LongyanReader\Trace\lookups.jsonl` has two lines with the app's exe name and no text; turn history off and look up again: no new line. The Windows trace has never run anywhere (report 24, W4).

**Version**
- `<Version>` in windows/LongyanReader/LongyanReader.csproj still says 1.0.1. The file names above assume 1.1.0 (the installer takes three parts from the exe). If this goes out as 1.0.2, rename this file and the two installers.
