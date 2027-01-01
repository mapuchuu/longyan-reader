<p align="center">
  <img src="docs/media/icon-2.png" width="96" alt="">
</p>

<h1 align="center">Longyan Reader</h1>

<p align="center">An offline Chinese dictionary for Mac and Windows.</p>

<p align="center">
  <a href="https://github.com/mapuchuu/longyan-reader/releases/latest/download/LongyanReader.zip"><img src="docs/media/download-mac.svg" width="248" alt="Download for Mac"></a>
  <a href="https://apps.microsoft.com/detail/9MSR9JKZKR50"><img src="docs/media/download-windows.svg" width="248" alt="Download for Windows from the Microsoft Store"></a>
</p>

<p align="center">
  <a href="https://github.com/mapuchuu/longyan-reader/releases"><img width="196" alt="Total downloads" src="https://img.shields.io/endpoint?style=for-the-badge&label=downloads&labelColor=24292f&color=0965da&url=https%3A%2F%2Fraw.githubusercontent.com%2Fmapuchuu%2Flongyan-reader%2Frefs%2Fheads%2Fstats%2Fdownloads.json"></a>
</p>

<p align="center">
  <a href="#macos-installation">Mac setup</a> · <a href="#windows-installation">Windows installers</a> · <a href="https://longyan.app">Demo</a>
</p>

<p align="center">
  <a href="https://longyan.app"><img src="docs/media/demo-4.webp" width="720" alt="Longyan looks up 白 in three contexts. It means “free of charge” in 白送, “to explain” in 辩白, and “clear” in 很白的道理."></a>
</p>

Select simplified or traditional Chinese text in an app and click the eye beside it. You can also press **⌃⌥L** on Mac or **Ctrl+Alt+L** on Windows.

## Chinese definitions depend on context

Longyan uses the surrounding sentence to choose a definition for the selected word.

- 最近工作太卷了，我想**躺平**。 Here, 躺平 means “to opt out of the rat race.”
- 医生让他在检查床上**躺平**。 The doctor is asking him to lie flat on the exam table.

Select a whole sentence for an English translation. Click a word in the translation card to see its Mandarin pinyin, other definitions and usage notes.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/cards-1-dark.png">
    <img src="docs/media/cards-1-light.png" width="774" alt="Longyan selects the slang meaning of 躺平. The sentence card shows the translation and a definition for each word.">
  </picture>
</p>

## macOS installation

Requires Apple silicon and macOS 15 or later. Allow about 4 GB of free space with the optional reading model.

1. [Download the zip](https://github.com/mapuchuu/longyan-reader/releases/latest/download/LongyanReader.zip), unzip it and drag Longyan Reader to Applications.
2. Open Longyan Reader. If macOS asks for confirmation, click **Open**.
3. Click **Open System Settings** and enable Longyan Reader under **Accessibility**. On macOS 27, the setting is **Device Control and Data Access**. If the app is missing, click **+** and select it from Applications.
4. Download the 2.7 GB reading model or choose **Later**. You can download it from the menu bar at any time.

If you use [Homebrew](https://brew.sh), run this instead of step 1.

```sh
brew install mapuchuu/tap/longyan-reader
```

The Mac app is signed and notarized. If you upgraded from 0.1 and selections stopped working, turn the permission off and back on.

## Windows installation

Install from the [Microsoft Store](https://apps.microsoft.com/detail/9MSR9JKZKR50) for automatic updates. The welcome window lets you download the 2.7 GB reading model and choose whether to start Longyan at login.

Longyan runs on 64-bit Windows 10 (1809 or later) and Windows 11. You’ll need 8 GB of RAM and about 4 GB of free space. On x64, the reading model requires AVX2 and FMA. The dictionary still works without them.

### Standalone installers

[Download for x64](https://github.com/mapuchuu/longyan-reader/releases/download/windows-v1.1.0/LongyanReader-Setup-1.1.0-x64.exe) · [Download for Arm64](https://github.com/mapuchuu/longyan-reader/releases/download/windows-v1.1.0/LongyanReader-Setup-1.1.0-arm64.exe)

Check **Settings → System → About → System type** if you’re unsure which to use. These installers are unsigned and install for your account only. Windows may show an unknown publisher warning. If Smart App Control blocks the installer, use the Store version.

Double-click the Longyan icon by the clock to open Settings. You can change the shortcut there. Right-click the icon for history and update checks.

## Shortcuts and lookup history

- In a browser, select the text first. In some Mac apps, including TextEdit, you can also point to a word and press **⌃⌥L**.
- To resize a card, drag its bottom-right corner on Mac or hold **Ctrl** and scroll on Windows. Press **Esc** to close it.
- To review words, open **Lookup History**. You can search your history or export it to Anki or a spreadsheet. To add a word directly from a card, open Anki with [AnkiConnect](https://ankiweb.net/shared/info/2055492159) installed.

## Dictionary and reading model

Longyan splits the sentence into words and looks them up in [CC-CEDICT](https://cc-cedict.org/). For words with several definitions, it gives a local model the sentence and a numbered list of definitions. The model picks one. It generates the sentence translation separately.

The dictionary, pinyin and notes work without a model. Definitions appear in dictionary order until a model is available.

Longyan uses Qwen 3.5 4B through [llama.cpp](https://github.com/ggml-org/llama.cpp). On Mac it can reuse a local `qwen3.5:4b` model from [Ollama](https://ollama.com) or use Apple Intelligence on macOS 26 if enabled.

## Benchmark tests

Longyan chose the correct definition in 168 of 175 lookups from real reading passages.

We also tested four models on the same 52 sentences.

| Model | Correct definitions | Time per lookup |
|---|---:|---:|
| Qwen 3.5 4B (default) | 51/52 | 0.15 s |
| Qwen 3.5 9B | 51/52 | 0.62 s |
| Apple Intelligence 3B with tie-break rules | 38/52 | 0.55 s |
| Qwen 3.5 2B | 35/52 | 0.18 s |

See the [full results](DEVELOPMENT.md#the-model) and [test instructions](DEVELOPMENT.md#testing).

## Privacy

Longyan reads the selection and nearby text to decide whether to show the eye. If an app doesn’t expose the selection, Longyan can copy it and restore the clipboard. In that case it only has the selected text.

Lookups run on your computer. History is on by default. Use **Keep History** to keep the last 30 days, clear your history or turn it off. Longyan also keeps local diagnostic counts for up to 30 days. These exclude the text you read. Turning off history stops the counts too.

The app connects to the internet to download the model and check for updates. **Report a Problem** opens a GitHub issue with diagnostic details. GitHub receives those details when the page opens. You decide whether to post the issue.

[Privacy and local file locations](https://longyan.app/privacy.html)

## Troubleshooting

**The eye doesn’t appear.** Check the first line of the menu for a permission warning. Select the text and try the keyboard shortcut. On a Mac you can also right-click the selection and choose **Services → Look Up in Longyan**.

**The definition is wrong.** Select another definition on the card. To [report a mistake](https://github.com/mapuchuu/longyan-reader/issues/new?template=wrong-meaning.yml), include the word and the sentence it came from.

**There’s no sound on Windows.** Add a Chinese voice under **Settings → Time & language → Speech**.

<details>
<summary>Uninstall Longyan Reader</summary>

On Windows, uninstall Longyan Reader from **Settings → Apps**. This also removes the reading model, settings and history.

On Mac, `brew uninstall --zap longyan-reader` removes a Homebrew installation and its data. For a manual installation, quit the app and move these items to the Trash.

- Longyan Reader in Applications
- `~/Library/Application Support/LongyanReader` (model and history)
- `~/Library/Logs/LongyanReader`, if present
- Entries named `LongyanReader` or `com.mapuchuu.longyanreader` in `~/Library/Caches` and `~/Library/HTTPStorages`

Remove Longyan Reader from Accessibility and Login Items in System Settings. To delete its preferences, run `defaults delete com.mapuchuu.longyanreader` in Terminal.

</details>

## About Longyan

Longyan (龙眼) means “dragon eye.” It’s the Chinese name for the longan fruit.

See [DEVELOPMENT.md](DEVELOPMENT.md) for build instructions and [CONTRIBUTING.md](CONTRIBUTING.md) for bug reports and pull requests.

## License

Longyan Reader is available under the [MIT license](LICENSE).

[CC-CEDICT](https://cc-cedict.org/) © MDBG and contributors is licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The dictionary files, notes, examples and cues in `Resources/` use the same license. Claude wrote the notes, which were checked against the dictionary. Model choices and translations can be wrong.

The word frequencies in `notes/frequency.txt` come from [jieba](https://github.com/fxsjy/jieba) (MIT). [llama.cpp](https://github.com/ggml-org/llama.cpp), [Sparkle](https://sparkle-project.org) and [WinSparkle](https://winsparkle.org) use the MIT license. The optional Qwen model uses Apache 2.0.
