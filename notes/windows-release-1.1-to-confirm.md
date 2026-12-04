<!-- Not release notes. The checks still owed before a line may go into the notes beside this file. Reconciled 2026-12-04 against the code at 288db04 and CI run 47147278285 (all jobs green). -->

## TO CONFIRM (delete this file at release)

**Moved into the notes on 12-04** (seen in the Windows VM or checked in CI)
- Work starts at the eye; low priority; the Japanese and Cantonese line; the tray's top line (only "not downloaded" was seen); Listen says the word or the clause (checked as text, never heard: the VM has no Chinese voice).

**Still out of the notes**
- Translations inside a sentence start sooner. True from the second one after the model loads; the first is not faster.
- The app finds the selection under the mouse when the focused element has none. Never seen to find anything.

**In the notes but not seen on Windows at the final code**
- The counting note for 张 in 给我一张纸 (the data fix came after the VM look-over).
- 得 as děi in 我还得等, 我得走了, 老师得去开会 (the rule changed after the VM look-over).
- The count of lookups: written with history on, nothing with history off, deleted by Clear. Last seen at b755634; the day code changed after.
  - Check for all three: one pass in the VM with the build from run 47147278285.

**Version**
- The csproj says 1.0.1 here and 1.1.0 on r12/relprep. No 1.1.0 installer has been built yet; CI on the merged commit is the first.
