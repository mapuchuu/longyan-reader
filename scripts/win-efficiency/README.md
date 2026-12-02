# Windows efficiency benchmark

Measures what can't be reasoned out about the reading model on a CPU: how long word and phrase
cards take with an article's worth of text around them, what they read, and what the machine's
policy (Sources/LongyanCore/ModelPolicy.swift) changes. The numbers before 1.2 are in
longyan-reader-scope-1.2/21-windows-ci-before.md (run 46851791683); the same eleven lookups
here give the numbers after.

| Set | Settings | What it measures |
|---|---|---|
| base | the policy as shipped, twice, and with a 20 s warm-up | the numbers today, and the run-to-run noise |
| asbefore | `LONGYAN_KEPT_PROMPTS=2 LONGYAN_LOW_PRIORITY=0` | what a switch can put back as before 1.2 (one-meaning words and the grown kept starts can't be: use report 21) |
| prefix | `LONGYAN_PRIME=0` | the kept prompt starts not primed |
| threads | `LONGYAN_THREADS=2`, `4` | threads, against the policy's count |
| reload | `LONGYAN_IDLE_UNLOAD=15` and `0`, on reload.tsv | unload when idle, load again, the working set given back |
| eye | eye.tsv | eyes nobody clicked (requests made for them), the first card through the eye |
| cancel | cancel.tsv | a second selection while the first card's prompt is being read |
| trace | trace.tsv, the trace on in a folder of its own | the trace's lines, and that they hold no text |

- `make-lookups.py` writes the .tsv files. The passage is ours, written for the test.
- `run.sh BIN RESOURCES MODEL OUT [SET...]` runs them through BridgeCheck with
  `LONGYAN_TIMING=1`; `summarize.py OUT` prints the tables and writes `results.tsv`.
- BridgeCheck reads step lines between lookups when run with the model: `@wait SECONDS`,
  `@mem LABEL`, `@trim`, `@eye S`, `@hover S`, `@click`, `@second S`, `@second-eye S`
  (windows/BridgeCheck/Program.cs, `Step`), and `LONGYAN_CHECK_TRACE=folder` turns the trace on.
- `hog.ps1` holds memory, so a 16 GB runner behaves like a PC with less.
- `laptop.ps1` is the 10-minute test for a real PC, from the `efficiency-kit-x64` (or
  `-arm64`) artifact.

In CI: `windows.yml`'s `efficiency` job, x64 and ARM64. It runs only on a branch named
`win/efficiency` or a manual run of the workflow. Results are on the run's summary page and in
the `efficiency-x64` and `efficiency-arm64` artifacts.

Not checked by this: accuracy, beyond "cards unlike base" on these eleven cards.
