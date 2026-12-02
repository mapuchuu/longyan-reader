#!/bin/bash
# The Windows efficiency benchmark (longyan-reader-scope-1.2/21-windows-ci-before.md for the
# numbers before 1.2, 27-windows-ci-after.md for after). Runs the lookups in lookups.tsv (and the
# other .tsv files here) through BridgeCheck once per setting and keeps each run's cards and
# timing lines in OUT. Usage (Git Bash on Windows, from the repo or the kit folder):
#   scripts/win-efficiency/run.sh BIN RESOURCES MODEL OUT [SET...]
# BIN holds BridgeCheck.exe and the native DLLs, MODEL is the 4B Q4_K_M file. SET picks groups:
#   base once asbefore prefix threads reload eye cancel trace   (default: all but once)
# Every setting is the machine's own policy (ModelPolicy.swift) unless it names a switch there.
set -uo pipefail
bin=$1; res=$2; model=$3; out=$4; shift 4
sets=${*:-base asbefore prefix threads reload eye cancel trace}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
w() { if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi; }

# run NAME LOOKUPS MODEL [ENV=VALUE...]
run() {
  local name=$1 lookups=$2 m=$3; shift 3
  echo "== $name: $*"
  env "$@" LONGYAN_TIMING=1 LONGYAN_CHECK_MINUTES=6 "$bin/BridgeCheck.exe" "$res" "$lookups" "$(w "$m")" \
    > "$out/$name.txt" 2> "$out/$name-log.txt" || echo "   (exit $?)"
  echo "settings: $*" >> "$out/$name-log.txt"
  grep -aE "^(card [0-9]+:|second [0-9]+:|eye [0-9]+:|timing: load|peak memory|memory |waited|trimmed|trace )" "$out/$name-log.txt" | cut -c1-200
}
L="$here/lookups.tsv"
for s in $sets; do
  case $s in
    base)
      # Twice: the difference between the two is the noise every other number is read against.
      run base "$L" "$model" X=1
      run base-again "$L" "$model" X=1
      # The eye was up 20 s before the first card (the instructions primed first).
      run base-warm "$L" "$model" LONGYAN_CHECK_WARM=20 ;;
    once)      # base, one run (for the runs with memory taken)
      run base "$L" "$model" X=1 ;;
    asbefore)  # what a policy switch can put back as it was before 1.2: whole-prompt states
               # kept (2, as before) and the model's threads at normal priority. One-meaning
               # words skipping the model and the grown kept starts have no switch: for those,
               # the numbers before are report 21's.
      run as-before "$L" "$model" LONGYAN_KEPT_PROMPTS=2 LONGYAN_LOW_PRIORITY=0 ;;
    prefix)    # the kept starts not primed (and kept only from 64 tokens), as LONGYAN_PRIME=0 was before
      run prefix-off "$L" "$model" LONGYAN_PRIME=0 ;;
    threads)   # the policy's count is the fast cores' threads less one
      for t in 2 4; do
        [ "$t" -le "$(nproc)" ] && run threads-$t "$L" "$model" LONGYAN_THREADS=$t
      done ;;
    reload)    # unload after 15 idle seconds, load again; then the working set given back
      run reload "$here/reload.tsv" "$model" LONGYAN_IDLE_UNLOAD=15
      run reload-keep "$here/reload.tsv" "$model" LONGYAN_IDLE_UNLOAD=0 ;;
    eye)       # eyes nobody clicked, and the first card through the eye (eye.tsv)
      run eye "$here/eye.tsv" "$model" X=1 ;;
    cancel)    # a second selection while the first card is reading (cancel.tsv)
      run cancel "$here/cancel.tsv" "$model" X=1 ;;
    trace)     # the trace on, in a folder of its own; BridgeCheck prints its lines
      rm -rf "$out/trace-files"; mkdir -p "$out/trace-files"
      run trace "$here/trace.tsv" "$model" LONGYAN_CHECK_TRACE="$(w "$out/trace-files")" ;;
    *) echo "unknown set: $s" ;;
  esac
done
python "$here/summarize.py" "$out" | tee "$out/summary.md"
