# Development

## Building

You need the Xcode Command Line Tools with the macOS 26 SDK. Full Xcode isn't required. The app itself runs on macOS 15 and later, Apple silicon only.

```bash
scripts/build-app.sh
open "build/Longyan Reader.app"
```

The first build also builds llama.cpp into `Vendor/` (`scripts/build-llama.sh`, about 20 seconds): release b11588 with `patches/llama.cpp-output-tokens.patch`. It runs again whenever the patch changes. If cmake and ninja aren't installed, it gets them from pip. Run it once before a bare `swift build`.

`scripts/build-app.sh --dev` adds the debug notification used by the probe and the usage simulation (see below). It's never in release builds, since any local process can post one.

Local builds are ad-hoc signed with a designated requirement on the bundle ID only, so the Accessibility permission carries over between rebuilds. Release builds don't do this, because that requirement would let any app with the same bundle ID inherit the permission.

## Code layout

The package has two targets.

- `Sources/LongyanCore` is everything that decides what a card says: the dictionary, the segmenter, glosses, notes and cues, the model prompts and their fallbacks, Anki, and the cards' state (`LookupState`, `PhraseState`, `PhrasePrep`). It's plain Swift and Foundation, so an app on another platform can build the same logic. Its declarations are `package`, visible to the app but not an API.
- `Sources/LongyanReader` is the Mac app: reading the selection through Accessibility, the eye, the cards' SwiftUI views, the menu, windows, updates and the CLI.

Each decision that both apps make lives in one place in the core, so the Mac and Windows can't drift apart:

- `LookupPlan.make` (`LookupPlan.swift`): what a selection opens, a word card, a phrase card or a hint and why. Every trigger goes through it: the eye, the shortcut, Services, and the Windows app through the bridge.
- `TextNormalizer.normalize` (`TextNormalizer.swift`): cleans the text once, inside `LookupPlan.make`: invisible characters, line breaks inside a sentence, spaced-out characters, pinyin written after or above each character, citation marks. It also says what the text is (`TextKind`: Mandarin, Japanese, Cantonese, mixed, no Chinese), which the card's line reads.
- `Segmenter.split` and `Split` (`Segmenter.swift`, `Split.swift`): one split of the text around the selection. A phrase card's rows, a selection widened to whole words, and the word a click opens (`Split.target(at:)`) all read the same split. The splitter's word lists are data, in `Resources/splitter-rules.tsv`.
- `CardWork` (`CardWork.swift`): the work started before a click. The apps say what happened (the eye appeared, the pointer reached it, it went; a card opened or closed); it decides what to load, start, hand to the card and stop.
- `ModelPolicy` and `MachineProfile` (`ModelPolicy.swift`): every number that depends on the machine, in one table: when work starts, how long a card waits, threads, saved states, when the model is let go. The profile is `gpuRoomy` (a Mac with 16 GB or more), `gpuTight` (less), `cpu` (every PC for now) or `other` (Ollama). The Windows app reads a line with `ly_policy(name)`.
- `AppStatus` and `StatusCenter` (`AppStatus.swift`): what the app can and can't do right now, and the one sentence to say about it. The Mac menu's top line, the welcome window, the cards' "Dictionary order · …" lines, and the Windows tray and windows all take their words from here.
- `EyePolicy` (`EyePolicy.swift`): whether to offer the eye for a selection no reader could read, and whether ⌘C may be sent (not in games, virtual machines or remote desktops). It also holds the fixed list of apps known to give text only by copying.
- `Trace` (`Trace.swift`, `TraceSummary.swift`): the local count of lookups described in the README's Privacy section. Its line type has no string field, so it can't hold text.
- The reader chain (`SelectionReader.swift` on the Mac): an ordered list of sources (the focused element, Preview's PDF view, the selected text alone; with the shortcut, the word under the pointer and a spreadsheet cell), each recording why it passed (`ReadOrigin`, `ReadStep`, `ReadMiss` in `Reading.swift`). `readRetrying` makes one more pass a quarter of a second later when the first was too early. Each pass has a budget of 40 Accessibility calls and 150 ms. The Windows reader (`SelectionReader.cs`) fills the same `ReadOrigin`.

The few things the core needs from the system come through `Platform` (`Platform.swift`): a Chinese word splitter, an English part-of-speech tagger, a fallback sense picker and a translator. On the Mac, `AppleServices.swift` fills them with NLTokenizer, NLTagger, Apple's on-device model and the Translation framework, at the start of `Main`. The cards' state classes use Observation (`@Observable`), which SwiftUI reads directly.

`scripts/parity.py` checks that a change to the core, or another platform's build, gives the same results. It runs about 940 sentences through the segmenter, every one-character click, every two to five character selection, every word's senses and every dictionary definition's card wording and part of speech, and writes them to a folder. Run it before and after, then compare the folders, or pass `--against` the earlier folder:

```bash
python3 scripts/parity.py .build/release/LongyanReader /tmp/before
# …change something, swift build -c release…
python3 scripts/parity.py .build/release/LongyanReader /tmp/after --against /tmp/before
```

It takes about four minutes and doesn't use the model. `scripts/evals.sh` covers the model's side.

## How a lookup works

1. **Trigger.** When you finish a selection (a drag or a double-click) the eye button appears near the pointer. It goes away on the next click, key press or scroll, or after 6 seconds. ⌃⌥L does the same from the keyboard. With nothing selected it looks up the word under the pointer where the app gives a position's text (native text views such as TextEdit, and a cell in Numbers); no web page does. **Look Up in Longyan** in the Services menu (`LookupService.swift`, registered in the Info.plist that `scripts/build-app.sh` writes) hands over only the selected text; the sentence around it is read with Accessibility when the selection there is the same text.
2. **Reading the selection.** The app asks the frontmost app for the selected text and the paragraph around it through the Accessibility API, down the reader chain above. Native text views report a character range, web views (Safari, Chrome) a text-marker range, and Chrome and Electron apps have their accessibility tree switched on the first time. In Chromium the reader climbs from the text node to the block that holds the sentence. If an app won't report its selection, the app sends ⌘C, reads the clipboard and puts the old clipboard back. That route has no surrounding context. When nothing could be read, `EyePolicy` decides whether the eye is still offered: a drag over files in Finder gets none.
3. **Word or phrase.** `LookupPlan.make` decides: a single dictionary word gets the word card; anything longer gets the phrase card; text with no Chinese, or over 400 characters, gets a hint.
   - The word card shows the [CC-CEDICT](https://cc-cedict.org/) sense the model picked for this sentence, plus any note. The model only ever picks from the dictionary's list. It never writes definitions.
   - The phrase card opens straight away and fills in from the top: the translation as it's generated, then each word's meaning as the model picks it.

On a Mac, work starts when the eye appears, while you move to click it, so the card is often ready when it opens. If the eye goes without a click, the work stops half a second later; closing a card stops its work too, unless it's pinned. On a PC (the `cpu` profile) the model starts loading with the eye, but a card's work starts only when the pointer reaches the eye, or on a click or the shortcut, and the model's threads run below normal priority. A selection nothing could read loads nothing. A word with one meaning, or one settled by a rule, never asks the model.

A phrase's words are picked in streamed requests of up to eight words, since the model answers one request at a time and per-word calls would queue up. Only the words in the rows the card shows (24) are asked about. `PhrasePrep.extend(to:)` asks for the next ones, but no card calls it yet. The translation starts in about 0.15 s and a sentence's words are done in 1 to 2 s (on an M5 Pro). A card that hears nothing from the model for `cardTimeout` (20 s on a Mac, 120 s on a PC) stops asking and says the model didn't answer.

Words are split by the system tokenizer plus dictionary rules: neighbouring single characters that form a dictionary word are joined (slang the tokenizer doesn't know, like 躺平, 摸鱼, 破防), and a degree adverb glued to the next word is split off (真心|疼 → 真|心疼). The lists those rules read are in `Resources/splitter-rules.tsv` (十|分钟, 两|个|人). A token the dictionary lacks is split into its commonest words (这|时候, 小|姑娘). A line stays in the rules only if it raises a row of `scripts/evals.sh --split` on one tokenizer and lowers none on either.

的 and 了 skip sense picking and show one fixed line (`GrammarWords.swift`). 了 reads liǎo after 不, or after 得 following a verb (受得了); after a pronoun 得 is the verb (他得了感冒), so 了 reads le.

If the model is unavailable or fails, cards still show the dictionary senses in their usual order.

## Cards

Cards use the popover material with a near-white (near-black in dark mode) surface on top, so they don't look grey. Appearance in the menu sets Light, Dark or Match System, and a style: Classic, or Liquid Glass on macOS 26.

Size changes are animated inside the card, never by animating the window. The window is a transparent frame with room for the card's shadow and is resized instantly (grown before an expansion, shrunk after a contraction), so no window edge or stale shadow shows mid-animation.

Dragging the bottom-right corner zooms the card from 0.8× to 2.2×. Word and phrase cards remember their zoom separately, and double-clicking the grip resets it. Cards can be dragged from anywhere else, and a dragged card stays open while you scroll.

## The model

The sense picker and translator is Qwen 3.5 4B (Q4_K_M), run in the app with [llama.cpp](https://github.com/ggml-org/llama.cpp) (release b11588 with one patch, built by `scripts/build-llama.sh` and bundled in `Contents/Frameworks`).

The model file isn't bundled. `ModelDownloader.swift` fetches `Qwen3.5-4B-Q4_K_M.gguf` from `unsloth/Qwen3.5-4B-GGUF` at a pinned revision, trying hf-mirror.com first and then huggingface.co. It resumes partial downloads and keeps the file only if its SHA-256 matches. It goes to `~/Library/Application Support/LongyanReader/models/`. The file is byte-identical to Ollama's `qwen3.5:4b`, so if Ollama has it the app uses that copy instead. `LONGYAN_GGUF` points at any other file.

Without the file the app uses [Ollama](https://ollama.com) if it's running, and Apple's on-device model otherwise (macOS 26 only). `LONGYAN_BACKEND=ollama` forces Ollama for comparison. Choosing Apple's Model Only under Reading Model, or setting `LONGYAN_MODEL=apple`, turns the local model off.

Some details:

- The context is 2,048 tokens. The model is let go after `idleUnload` seconds counted from the last thing a reader asked for (work started before a click doesn't count): 5 minutes on a Mac with 16 GB or more, 2 on one with less, 15 on a PC with 16 GB or more and 5 on one with less.
- The weights are mapped from disk, not copied, so the app's own memory footprint with the model loaded is about 0.6 GB. macOS can drop the mapped pages under memory pressure and read them back later. When macOS warns that memory is low, the saved states below are dropped, and the model too if nothing has used it for 20 s; when it's critical, the model is unloaded at once. For a minute after pressure took the model, only a card the reader asks for loads it again. `--pressure FILE` checks this: it translates FILE's 【】 lines, runs the policy's cases (a warning just after use, after 20 s unused, an eye and a card in the hold-off, critical) and says ok or FAILED for each, comparing the answers after each. With the table's own times it takes about three minutes; `LONGYAN_PRESSURE_IDLE` and `LONGYAN_PRESSURE_HOLDOFF` shorten them, and `LONGYAN_IDLE_UNLOAD` of 2 to 10 seconds runs the idle clock's cases instead. With `wait` (and `LONGYAN_IDLE_UNLOAD=0`, so the idle unload doesn't look like pressure) it waits for real notices instead, from `sudo memory_pressure -S -l warn` or `-l critical`. None of this has been tried on a real 8 GB Mac.
- Only the last token's next-word odds are read, so the context keeps room for one (`n_outputs_max`). The default sized llama.cpp's work buffer for every token of a batch: 507 MB instead of 79.
- Qwen 3.5 is a hybrid model, and its recurrent state can't be cut back to a shared prefix. So on a Mac with 16 GB or more the state at the end of each of the last two prompts is saved (58 to 81 MB each), and a repeated prompt, such as a card prepared and then opened, skips re-reading it; tight Macs and PCs save none (`keptPrompts`). The state after each kind of prompt's fixed start is kept too (`PrefixStore.swift`): a pick's instructions, a translation's, and a translation's with its worked examples. A prompt starts from the longest kept start it begins with, so a new passage reads only its own turn. `--prefix-check` tests those rules with no model. Saved states live in their own pages: in Swift arrays, the freed ones stayed with the process and the footprint grew past 1 GB. `LONGYAN_LLAMA_LOG=1` shows llama.cpp's own log.
- The model can only write the tokens in `Resources/output-tokens.txt` (67,535 of 248,320: everything in CC-CEDICT's English definitions, single-token English words, ASCII and control tokens; `scripts/make-output-tokens.py` makes it). Our llama.cpp patch adds `llama_model_set_output_tokens`, which copies only those rows of the output table to the GPU. The full table is shared with the input side and loads on the CPU side, so only the rows the prompt looks up are read. On the t3 set, resident memory went from 3,115 to 2,830 MB and each written token from 15.7 to 13.4 ms. The footprint rose from 544 to 684 MB, since the GPU copy of the kept rows counts there and the mapped file doesn't. Timing also moves: the kept logits are read back at once, so the wait for the prompt's last token counts as prompt time (about 11 ms more) instead of answer time. Picks read only digits and replies are English, so nothing else is needed. On the t3 set 12 of 570 translations changed, judged blind: on the test split one got better and one turned wrong (81% right either way), and dev was unchanged. Real reading was the same (P 132/136, T 49/52). `LONGYAN_TRIM=0` keeps the whole table.
- Picks aren't generated as text. The answer up to each number (`{\n  "w01": `, or `等=` on a phrase's line) is added to the prompt and the number is read from the model's probabilities for the next token. That's one pass per word instead of one per token, with identical results in about half the time: a single word takes about 0.13 s, a phrase 0.21 s. `LONGYAN_PICK=generate` generates them instead, for comparison.
- On real reading, even picks with under 50% confidence were mostly right (9 of 11), so no pick is held back for low confidence.
- A selection's translation, read in its sentence, often went on to finish the clause (卷了，我想 "…I want to lie flat"). So the English glosses of the sentence's other words, minus any the selection's own words share, are kept out while decoding (`OutsideWords.swift`). Once the selection's words are all said and the next word would be a kept-out one, the reply stops there. Only the built-in model does this. `LONGYAN_NO_BAN=1` turns it off and `LONGYAN_BAN_LOG=1` prints the kept-out words.

  On 11 held-out sentences (574 fragments from `--parts`, judged blind), it cut leaks from 172 to 144 and made 6 more replies broken (13 to 19). Real-T went from 48 to 49 of 52, at the same ~250 ms. It misses synonyms the dictionary doesn't list (回家 "home" became "go back"). Tried and dropped: translating the whole sentence and copying the selection's words out of it under a grammar. The model split the sentence's English badly and leaked more (9 of 20 fragments against 4 of 20). Prompt changes were tried earlier and didn't help either.

| Sense picker | Note test (52 held out) | Wrong notes | Main test (29) | Per lookup |
|---|---|---|---|---|
| Apple 3B + tie-break rules | 38 | 5 | 22 | ~0.55 s |
| **Qwen 3.5 4B (default)** | **51** | **1** | **25** | **~0.15 s** |
| Qwen 3.5 2B (not used) | 35 | 2 | 22 | ~0.18 s |
| Qwen 3.5 9B (not used) | 51 | 0 | 25 | ~0.62 s |

Rewording the prompt for Apple's model (meanings by name, examples in the prompt) didn't help: 33 to 38 out of 52 in every variant. The tie-break rules (matching against the translation, asking a two-option question both ways round) only run with Apple's model; with Qwen they overrode correct answers. With Apple's model, words whose meaning is settled without it skip the model call: grammar words by position, then a sense the translation agrees with, except for words that have notes.

## Anki

`Anki.swift` adds cards through [AnkiConnect](https://ankiweb.net/shared/info/2055492159), which answers on 127.0.0.1:8765 while Anki is open. The app checks for it at launch, when the eye appears and when the menu opens (at most every 10 s), and a card shows its Anki button only if the last check got an answer. The first card added creates a "Longyan Reader" note type (Chinese, Pinyin, Meaning, Sentence, Dictionary, Note) and the deck chosen under Anki Deck. A word already in that deck opens as added. To test without Anki, run `python3 scripts/fake-ankiconnect.py`. With Anki open, give it a port (`fake-ankiconnect.py 8766`) and start a `--dev` build with `open --env LONGYAN_ANKICONNECT_PORT=8766 "build/Longyan Reader.app"`; the usage simulation then checks Add to Anki too.

## The dictionary

The dictionary ships compiled (`DictionaryFile.swift`): headwords sorted by their UTF-8 bytes and found by binary search in a file read straight from disk. It opens in about 3 ms with almost nothing copied into memory, where parsing the text took 1.4 s and 85 MB. `scripts/build-app.sh` writes it with `--compile-dict`, which reads every headword back and fails on any difference. Run from the repo, the CLI still parses `Resources/cedict_ts.u8`.

The CC-CEDICT release is committed, so every build uses the same dictionary. `scripts/fetch-cedict.sh` moves to a newer release, keeping it only if `--check-data` still passes.

## Testing

The binary has a command-line mode for testing without the hotkey:

```bash
B=".build/release/LongyanReader"
$B --status [all]                                   # dictionary, model, machine profile and policy table, status
$B --lookup "他长得很高。" 长                        # segment, list senses, pick one
$B --phrase "快递员每天晚上都要上夜班分拣包裹。"       # the phrase card's pipeline
$B --segment-file sentences.txt                     # word split for each line
$B --eval                                           # labelled cases: word, sense and tag accuracy
$B --check-data                                     # notes, examples, cues and sense order still match the dictionary
$B --render "明朝实行海禁，闭关锁国。" 锁 out.png       # draw the word card to a PNG
$B --render-phrase "明朝实行海禁，闭关锁国。" out.png 闭关锁国   # draw the phrase card with one word expanded
$B --render-onboarding offer out.png                # draw a state of the welcome window
```

`LONGYAN_APPEARANCE=light|dark` sets the appearance of renders, and `LONGYAN_RENDER_CLEAR=1` drops the backdrop (used for the website's images).

More modes, each described in a comment where it's handled in `CLI.swift`:

| Mode | What it does |
|---|---|
| `--menu`, `--render-menu OUT.png` | The menu bar menu's lines, as text or a picture. |
| `--bench FILE` | Runs a file of lookups (`kind<TAB>text` with the selection in 【】) and records each model request: tokens read, reused and written, and two hashes, `#prompts` and `#answers`. Tokens, calls and hashes carry over between machines; milliseconds don't (`Bench.swift`). |
| `--bench-cancel FILE [ms]` | `--bench`, with every second item cancelled mid-read first. `#prompts` and `#answers` must equal `--bench`'s. |
| `--card-work FILE` | A script of eyes, hovers, clicks and closes against `CardWork`, counting the model requests asked, answered and stopped (`CardWorkCheck.swift`). |
| `--pressure FILE [wait]` | Memory pressure and the idle clock, above. |
| `--edge FILE [ms]` | The lookup path from `LookupPlan.make` on, for a file of selections, printing what each card would hold (`EdgeHarness.swift`). |
| `--read-app BUNDLE-ID [eye\|hotkey] [x,y] [--show-text]` | The real reader on a running app's selection, then the plan. Lengths only unless `--show-text`; never sends ⌘C. Needs Accessibility for the terminal (`ReadApp.swift`). |
| `--read-check` | The readers' test against this process's own off-screen window; `scripts/read-check.sh` runs it. |
| `--normalize-check` | The text cleaning's fixed cases. |
| `--clean-file FILE…` | The cleaning on every line of the files: which rules changed which lines, and what kind of text each line is called. |
| `--trace-check` | The trace's test: the line type can't hold a string, and real Chinese lookups into a temporary folder write no text. |
| `--trace-summary [FOLDER]` | The trace as totals. Reads the files and prints; sends and changes nothing. |

Switches read from the environment:

- `LONGYAN_PROFILE=gpuRoomy|gpuTight|cpu|other` runs as that kind of machine, for the policy table. `--status` says which is detected.
- `LONGYAN_STATUS=<state>` shows that status whatever is true, on the menu, the windows and the cards' lines (`--status all` lists the states; `downloading:0.42` and `unreadable-app:WeChat` take a detail).
- `LONGYAN_FAULT=hang|fail|ok,…` makes the model hang or fail, one item per request, the last for every request after. Used with `--card-work` to check what a card does with a stuck model.
- `LONGYAN_BREAKER=tagger|runs|chars` swaps the tokenizer under the splitter's rules in the command-line modes: `tagger` is the Windows app's.
- `LONGYAN_SPLITTER_RULES=FILE` reads another copy of `splitter-rules.tsv`, to score a line added or taken out.
- `LONGYAN_TRACE_DIR=FOLDER` writes the trace there instead of Application Support. Set it for any test that reaches the trace.
- One line of the policy table, for a test run (`ModelPolicy.overridden`): `LONGYAN_PRIME=1|0`, `LONGYAN_PREFIX_MIN`, `LONGYAN_KEPT_PROMPTS`, `LONGYAN_THREADS`, `LONGYAN_THREADS_BATCH`, `LONGYAN_LOW_PRIORITY=1|0`, `LONGYAN_IDLE_UNLOAD` (0: never), `LONGYAN_CARD_TIMEOUT`, `LONGYAN_PRESSURE_IDLE`, `LONGYAN_PRESSURE_HOLDOFF`, `LONGYAN_FIRST_PICK`.

### Checks before a merge

- `swift build -c release` and `scripts/build-app.sh`, which must print 0 unmatched.
- `swift run longyan-core-check` must match `scripts/core-check-expected.txt`. It runs the core with no system services and is what `core.yml` runs on Windows and Linux. Its "what a pick reads" block is the gate for changes that mustn't alter what the model reads: `prompt lines … hash` covers every sense line a pick could be sent (definitions, their order, rare senses, pinyin, note hints, examples), `fixed prompt text … hash` the instructions, the answer's layout, the translation's worked examples and the chat template, and `pick data` the hand-written files a pick reads. They don't cover the passage taken from the page, how words are grouped into requests, rules that settle a sense with no request, or the model file: run the same `--bench` before and after for those. The check also prints the policy table for each kind of machine, so a changed number shows.
- `scripts/bridge-check.sh` runs the lookups in `scripts/bridge-check.txt` through the bridge's C interface, as the Windows app makes them, and must match `scripts/bridge-check-expected.txt`. The Windows build runs the same file from C#.
- `scripts/evals.sh --split` runs only the splitter rows: phrase rows and clicks on `notes/splitter-corpus`, on Apple's tokenizer and on the Windows app's, how many sentences the two split the same, and how many clicks open the row the phrase card shows. No model, about a minute.
- `scripts/read-check.sh` runs `--read-check` and compares with `scripts/read-check-expected.txt`. The terminal needs Accessibility.
- `--trace-check` and `--normalize-check` must pass.
- `scripts/edge-check.sh [names]` runs `--edge` on `notes/edge-inputs/*.jsonl` and diffs with the saved outputs in `notes/edge-inputs/before/`. It calls the model, so it's a diff to read, not a gate.
- `scripts/evals.sh` in full when the model's side changes. Its timings are this Mac's, so don't run it while something else uses the GPU.

Never regenerate an expected file to make a check pass without reading what moved.

`scripts/evals.sh` runs every test and compares scores and timings with `scripts/eval-baseline.tsv`. It exits with 1 on fewer right answers, more wrong notes, or anything more than 15% slower. `--update` saves a new baseline.

`notes/phrase-eval.tsv` has labelled sentences, half for tuning (D) and half held out (H): `--eval-phrase notes/phrase-eval.tsv H` scores the current picker. `notes/note-pick-eval.tsv` tests noted senses in pairs: a casual use that should land on the noted sense, and a plain use that shouldn't.

### Usage simulation

A scripted simulation drives the real cards through the same code paths as clicks and checks the results: the tint and surface before and after picking another meaning in every style and mode, early picks not being overwritten by the model, hint timers not closing the next card, picking and switching in phrase rows, live style switching, and fast repeated lookups leaving one card. It needs a `--dev` build opened with `open`, not run from a shell: started from a shell, macOS holds the shell's app responsible and the drag checks' mouse events don't arrive. Post the notification `simulate`; the report goes to `~/Library/Logs/LongyanReader/simulation.txt`, and your settings are restored afterwards.

Each lookup appends a few hundred bytes to `~/Library/Application Support/LongyanReader/History/lookups.jsonl` (in `~/Library/Logs/LongyanReader/` before 1.0; the app moves it at launch). Misses record why the selection couldn't be read. The trace writes beside it, in `Trace/`, while history is on; the simulation pauses it.

## Notes

Notes are written ahead of time, one per dictionary sense that needs one, and shipped in `Resources/notes.json`. Read `notes/style.md` before writing any: notes are one or two short, plain sentences.

New notes come in batches, most looked-up words first, then by frequency (`notes/frequency.txt`, from jieba):

- `scripts/notes-batch.sh next` picks the next words into `notes/batches/NN/` and prints their senses.
- Write the notes into the batch's `annotations.tsv`, `note-covers.tsv` (one note covering its paraphrase senses) and `examples.tsv`. Most senses need no note.
- `scripts/notes-batch.sh finish NN` checks them, merges them into `Resources/`, runs the tests and saves the scores in the batch folder.
- `scripts/notes-batch.sh status` shows progress.

Example sentences go into the model's prompt and can pull other words off their right sense (时候 and 那个 both did), so only add them for senses that are really distinct, and take a drop in the `finish` scores seriously. To drop an example that's already merged, remove it from `Resources/examples.json` as well as the batch.

The model sees each noted sense with the first sentence of its note. A few fixed casual patterns it never reads correctly (这不科学, 你可以啊) are settled without it by `Resources/note-cues.json`.

`NotesBuilder.swift` can also run a notes job through the Message Batches API (`--notes-submit`, `--notes-status`, `--notes-fetch`).

## Releases

1. Bump `version` in `scripts/build-app.sh` (1.0, 1.1, 1.0.1 for a fix) and commit. The build number is the commit count, so the tree has to be clean. Never rewrite main's history: a lower commit count would make the next release look older than the last. A fix that shouldn't carry main's other changes can go out from a pushed `release-<version>` branch made from the last release's tag (1.1.1 was v1.1 plus dictionary data); main's next release still has a higher count.
2. Run `scripts/release.sh notes.md`, where `notes.md` is what's new (shown in the update window). It signs the app with the project's Developer ID, notarizes and staples it (`scripts/notarize.sh`, a few minutes), and stops if either step didn't work.
3. Test the update locally (below) before publishing.
4. Run the commands it prints, in order: create the release as a draft with all three files, then publish it as latest (installed copies and the website follow `releases/latest`, which skips drafts and prereleases), then `scripts/check-release.sh`, then deploy the site. A draft first means the feed never points at a release that's missing a file.
5. Check the live feed (`curl -sL https://github.com/mapuchuu/longyan-reader/releases/latest/download/appcast.xml`) shows the new build number.

A bad release can't be pulled back: Sparkle never offers an older build, so the fix is a new release with a higher build number. Deleting the release only stops new downloads.

### Testing an update before publishing

Installed copies prefer a feed URL in their defaults over the one in Info.plist, so an older release can be pointed at a feed served from this Mac:

```bash
defaults export com.mapuchuu.longyanreader /tmp/longyan-defaults.plist   # put back afterwards
cd build/release-<version> && python3 -m http.server 8743 --bind 127.0.0.1 &
# a copy of the appcast with the enclosure URL pointing at http://127.0.0.1:8743/
defaults write com.mapuchuu.longyanreader SUFeedURL http://127.0.0.1:8743/appcast.xml
defaults write com.mapuchuu.longyanreader SULastCheckTime -date "2025-01-01 00:00:00 +0000"
```

Unzip the previous release somewhere, open it, and use Check for Updates (or set `SUAutomaticallyUpdate` and quit it). Afterwards the copy should be the new version, have no quarantine flag (`xattr`), keep its designated requirement (`codesign -dr -`), and still have Accessibility (the menu's top line says so when it is off). Then `defaults delete com.mapuchuu.longyanreader SUFeedURL` and import the saved defaults.

Tested from 0.1 (build 97) to 1.0 (build 128) on 2026-11-18: the update installed on quit, nothing quarantined, same requirement. A forged EdDSA signature was refused. An ad-hoc signed update with a good EdDSA signature was installed, which is why the release scripts refuse to sign ad-hoc.

Tested again from the real 0.1 to the notarized Developer ID 1.0 (build 174) on 2026-11-21: downloaded in the background, installed on quit, no quarantine, Gatekeeper accepts it as notarized. On this Mac Accessibility stayed on after the change of certificate, so no prompt appeared. That may not hold on every Mac, so the README and release notes say what to do if it asks.

The release is signed, zipped, and written to `build/release-<version>/` with `appcast.xml`. Installed copies read the feed from the latest release, so publishing the release is what ships the update. The zip is uploaded twice: once with the version in its name, which the appcast points to, and once as `LongyanReader.zip`, which the website's download button links to.

Three things are needed to make releases. The keys are kept outside the repo in `~/Library/Application Support/LongyanReader-signing/`, and need a backup:

- The Developer ID Application certificate, `developer-id.p12`, imported into `longyan-signing.keychain-db` in that folder (its password is in the login keychain under `longyan-signing`). The app's designated requirement names the team (`team_id` in `scripts/build-app.sh`), so every version is the same app as far as macOS is concerned and Accessibility stays allowed after an update. A lost certificate can be replaced by another one from the same team without users noticing; a different team can't.
- Sparkle's update key (in the login keychain, exported as `sparkle-private-key.txt`). Without it, installed copies will reject updates.
- The notary login, saved in the login keychain as the profile `longyan-notary` (`xcrun notarytool store-credentials longyan-notary --apple-id <Apple ID> --team-id <team>`, which asks for an app-specific password from account.apple.com). It can be made again at any time.

Releases up to 0.1 were signed with a self-signed certificate (`longyan-codesign.p12`, kept in the same keychain). 1.0 moved to Developer ID, so 0.1 users grant Accessibility once more after that update. Don't go back: every change of certificate costs every user the grant.

Sparkle's tools (2.10.1) are in the same folder. `release.sh` signs the feed with `sparkle-private-key.txt` when it's there, so it doesn't wait on a keychain prompt.

The binary's developer commands (`--notes-submit` and the other notes jobs) call the Anthropic API with a key from the environment or the `longyan-anthropic` keychain item. They only run from a terminal; the app itself never goes online except for the model download and update checks. (It also talks to Ollama and AnkiConnect, but only on this Mac.)

### Windows builds

`windows.yml` builds the Windows app on pushes to `shared-core` and to branches named `win/**` that change a file it uses, on `windows-v*` tags, and when it's run by hand. A change to the core or the C# on any other branch isn't compiled for Windows, so push it to a `win/` branch, or run the workflow on it, before merging C# you couldn't build here.

### Windows updates

The Windows app updates through [WinSparkle](https://winsparkle.org) 0.9.4 (MIT), which reads the same appcast format as Sparkle. `scripts/fetch-winsparkle.sh` puts its `WinSparkle.dll` for x64 and ARM64 in `Vendor/winsparkle/`, and the csproj copies the one for the build's arch. `windows/LongyanReader/Updates.cs` starts it. As on the Mac, it does nothing on the first launch, asks on the second whether to check automatically, then checks once a day. The tray has Check for updates…, and Settings has the switch and Check now.

Windows has its own feed: `appcast-windows.xml` on the `windows-feed` pre-release (`https://github.com/mapuchuu/longyan-reader/releases/download/windows-feed/appcast-windows.xml`). It can't be the Mac's feed: Windows releases aren't marked latest, `generate_appcast` rewrites the Mac's feed from scratch at every release, and WinSparkle would offer the Mac's zip, since an item without `sparkle:os` counts as any OS. Each Windows item has one enclosure per arch (`sparkle:os` `windows-x64` and `windows-arm64`), and WinSparkle takes the one for its own arch. The Mac's Sparkle never reads this feed (and it skips items whose `sparkle:os` isn't macOS anyway).

Updates install silently: the feed's `sparkle:installerArguments` are `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /OPEN=1`, so no installer window shows, and `/OPEN=1` (in `windows/installer/LongyanReader.iss`) opens the app again after, since it has already exited for the update.

The x64 app on an ARM PC moves to the native ARM64 build at its next update. WinSparkle picks the enclosure for the arch it was built for, and the x64 app can't be told otherwise, so `scripts/windows-feed.py` also writes `appcast-windows-x64-on-arm64.xml` beside the feed: the same items, each with its ARM64 installer marked `windows-x64`. An x64 app that finds itself on ARM64 (`IsWow64Process2` in `Updates.cs`) reads that one. Copies built before this read `appcast-windows.xml` and move on the update after.

Every installer is signed with ed25519, as the Mac's zips are, and the app runs only one whose signature matches the public key in `windows/update-key.txt`. Without that file (or a build number, which `windows.yml` passes as `-p:BuildNumber=$(git rev-list --count HEAD)`), the build has no updates: WinSparkle would run unsigned installers. To make the key, once, on the Mac with the signing folder:

```bash
scripts/windows-update-key.sh
```

It writes the private half to `~/Library/Application Support/LongyanReader-signing/windows-update-key.txt`, sets the repo's `WINDOWS_UPDATE_KEY` secret and writes the public half to `windows/update-key.txt`. Commit that file and back up the private one with the others: if it's lost, installed copies can never be updated.

To release:

1. Build both installers at one commit with the build number, and attach `LongyanReader-Setup-<version>-x64.exe` and `LongyanReader-Setup-<version>-arm64.exe` to a draft release tagged `windows-v<version>`, with what's new as its notes (shown in the update window).
2. Run the `windows-release` workflow with the version. It signs the installers, adds the version to the top of the live feed and attaches the result to the draft. Look at it.
3. Publish the release, not as latest: `gh release edit windows-v<version> --draft=false --latest=false`. The Mac's feed is the latest release's.
4. Run `windows-release` again with publish_feed. It replaces the live feed, which is what ships the update, and checks the live copy.

`windows.yml`'s updates job runs the same step on a local feed with a test installer and a key made for that run, then drives the app: the automatic check offers the x64 build and passes over a newer arm64-only one, a tampered installer is refused, and Install update runs the real one with the silent flags and the app exits for it. It runs again with the x64 app on an ARM runner, which reads the ARM feed and is offered the arm64-only version. The installer check (`windows/installer/test.ps1`) runs the real installer the way an update does and checks that the app opens again. To try one by hand, serve a feed from `127.0.0.1` and put `"updateFeed": "http://127.0.0.1:8743/appcast-windows.xml"` in `%LOCALAPPDATA%\LongyanReader\settings.json` (the Windows `SUFeedURL`); remove it afterwards. WinSparkle keeps its own settings in `HKCU\Software\LongyanReader\Updates`.

## Website

[longyan.app](https://longyan.app) is the static page in `site/`, deployed to GitHub Pages by `.github/workflows/pages.yml` on every push to `main` that changes it. The domain's DNS is on Cloudflare, set to DNS only (not proxied) so GitHub can renew the HTTPS certificate. `notes/site-design.md` has the design decisions; it lives outside `site/` so it isn't published.

The videos in `site/media/` aren't in git: they're assets of the `site-media` pre-release, and the deploy downloads them. To get them locally, run `gh release download site-media --dir site/media --pattern '*.mp4'`. To replace one, give it a new name, upload it with `gh release upload site-media <file>`, point `index.html` at it and push. Delete the old asset once the new one is live. Keep the release a pre-release, so it never becomes the "latest" release that the update feed and the download link use.

- The opening is one still screen: the words at the top (`index.html`, laid out by `opening.css`) and under them three fake Mac windows on black, on a rising diagonal: a browser on a café article in the middle (the key window), a group chat in front of it low on the left and a Notes list in front of it high on the right, lifted into the space beside the buttons. Under 1280 px wide the notes go; under 1000 px the browser is alone, under "Try it here.". On load 成龙 is selected in the browser, the eye comes up beside it and its card opens to its right (under it where there's no room beside), with "Picked from context" beside the picked meaning. `?still` and reduced motion open on that state at once. Without script the windows are still there, but nothing selects.
- `desk.css` is the windows: each one's chrome and contents, and where it sits first. Sizes and places are CSS variables on `.opening` (`--b-*` the browser, `--m-*` the chat, `--n-*` the notes, `--t-*` "Try it here."), worked out from the stage's width and the screen's height, so a short laptop screen keeps every window and the card above the fold. The group is `--G` wide and centred. The page lists the windows in the screen's order (chat, browser, notes), which is the order Tab takes. At home the two small windows are in front of the browser though it is the key one; pressing a title bar brings that window over the rest, and Play it again puts them back. The chat's right edge is over the browser's left margin (`--b-pad`), so it covers no line; the chat and the notes are sized to their contents. `opening.css` is the hero around them: the words, the stage, the quotes band and print.
- `desk.js` makes the windows work and doesn't care how many there are. Any Chinese marked `.d-s` inside a `.d-win` can be selected (click, double-click, drag, triple-click, a finger on a phone, or the arrow keys once Tab has reached a window's content); the eye floats over the page as the app's does (`Chip.swift`): 4 px after the selection's last character, centred on its row, and nothing in the text moves for it. Focus rings show only while the keyboard is in use. The card's controls are out of the page's Tab order: Tab reaches them from the eye, and off the last one goes on to what follows the eye, and clicking it (or ⌃⌥L, or Enter) opens the app's card from `card.js`. Windows come forward when pressed and move by their title bars (`.d-drag`), painting over the words; "Play it again" sends them home and plays the opening again. Every class is `d-`, `b-`, `m-` or `n-`, so nothing collides with `style.css`. A line's text must match a key in `site/desk-data.js` exactly, or it stays plain text.
- `scripts/desk-data.py` writes `site/desk-data.js` and `site/desk-open.js`. It reads each line on the desk with `--site-json`, adds the hand translations in `scripts/desk-translations.tsv`, and applies the corrections in `DESK_FIX`, `WORD_FIX` and `NOTE_FIX` (as `site-data.py` does for the demo). `CONSTRUCT` holds the one card built by hand: the app reads the opening's 成龙 as Jackie Chan, so the page reorders its senses (Jackie Chan first, as an ordinary dictionary has it), picks "to succeed in life" and adds a note. That card is not the app's output. `--merge` reads only lines that `desk-data.js` doesn't have yet. To change a line, change it in `index.html` and in `NEW`, then rerun; it stops on a phrase with no translation and prints the lines to fill in. `--cache DIR` reuses the app's output, and `--out DIR` writes somewhere else so you can diff against the live files. `desk-open.js` holds every line's selection table and the two opening cards, so the first frame doesn't wait for the full file; `--open-only` rewrites it from the current `desk-data.js`. Bump the `?v=` stamp in `index.html` after a rerun.
- `hero.js` drew an older opening. No page loads it now.
- `card.js` is the app's card for the web: the word card, the phrase card and the peek card, ported from `CardChrome.swift`, `Popup.swift` and `PhraseCard.swift` with the same sizes, dark colors, Liquid Glass, springs, row highlights, Listen, Copy, Pin, moving and resizing, and the "Part of" row a lone character's card shows. `openWord(data, anchor, inline)` with an element as `inline` builds the card into the page instead, as the statement's 躺平 card is: it stays put and isn't closed by clicks or scrolling. Keep it in step when the cards change.
- `links.js` holds what the rest of the page shares: the slow glide for in-page links, the download buttons (on a phone they send or copy the page's link) and the Windows links. `magnet.js` and `magnet.css` make the Download button lean toward the pointer.
- The data files are made by scripts, not by hand: `desk-data.js` and `desk-open.js` (the desk, above) and `data.js`, the statement's 躺平 card. `scripts/site-data.py` writes `data.js` from the demo sentences (`--site-json`, as above). Rerun it after a release build when the data changes, or after changing `DEMO`.
- `paper.js` draws the backdrops (sheets of colour over a night ground, like a Mac wallpaper) with one WebGL context. `motion.js` does the scroll reveals below the opening and the statement: its three lines come one at a time as you scroll, and the 躺平 card beside them shows a little more with each (the meanings, then the one picked, then the note). It also loads the video and tucks the nav away while you scroll down.
- `tiles.js` brings new words into the History tile; the other tiles' loops are CSS, run while `motion.js` marks a tile "live". `install.js` plays the install steps on the Mac screen: each scene is a CSS animation started by a class on the desk (`s0` to `s3`), laid out at 760 px (620 on a phone) and scaled to fit.
- `index.html` loads the stylesheet and scripts with a version stamp (`?v=…`). Change it when they change, so browsers and GitHub Pages' cache don't serve old copies.
- The film is `site/media/reading-13.mp4` (HEVC, 2560×1440, 60 fps, about 3 Mb/s, a keyframe every 10 s, no audio, fast start, about 13 MB) with `reading-13-h264.mp4` (H.264, about 5 Mb/s, about 21.6 MB) for browsers without HEVC, and `reading-13.jpg` (a frame from just after the fade-in) as its poster. It isn't a screen recording: it's an HTML set (windows, the site's `card.js` at the app's 1:1 size, a scripted pointer and a spring camera) where every frame is a pure function of time, captured with Playwright at 2560×1440 and encoded with AVAssetWriter; the source and steps are in `film/`. The cards show what `LongyanReader --site-json` returns for each sentence. To replace it, use new file names (browsers cache these) and update `index.html`; if its shape changes, match `aspect-ratio` on `.screen`.
- To preview, serve the folder (`python3 -m http.server --directory site`). `?still` turns off scroll motion for screenshots.

## Licenses

Data derived from CC-CEDICT (`Resources/cedict_ts.u8`, `Resources/sense-order.tsv`, `Resources/sense-everyday.tsv`, `Resources/extra-words.u8`, `Resources/output-tokens.txt`, and the compiled `cedict.bin`, shipped with the dictionary's license header in `Contents/Resources/Licenses/`) is CC BY-SA 4.0, as CC-CEDICT requires. llama.cpp (and our patch to it) and Sparkle are MIT; their licenses are in `Resources/licenses/` and ship with the app.
