#!/bin/bash
# Runs the app's lookup path (--edge, EdgeHarness.swift) on every notes/edge-inputs/*.jsonl and
# compares with the saved outputs in notes/edge-inputs/before/.
#
#   scripts/edge-check.sh            print what differs from the saved outputs
#   scripts/edge-check.sh --update   save this build's outputs
#   scripts/edge-check.sh c3 d1      only these files
#
# It calls the model (about six minutes for all files on an M5 Pro), so it is a diff to read,
# not a gate: a pick can move for reasons other than the change under test. Run it before and
# after a change to the text path and read what moved. Outputs go to build/edge/.
set -euo pipefail
cd "$(dirname "$0")/.."

binary=.build/release/LongyanReader
update=0
names=()
for a in "$@"; do
  case "$a" in
    --update) update=1 ;;
    *) names+=("$a") ;;
  esac
done
[ -x "$binary" ] || { echo "no build at $binary (run swift build -c release)" >&2; exit 2; }
if [ ${#names[@]} = 0 ]; then
  for f in notes/edge-inputs/*.jsonl; do names+=("$(basename "$f" .jsonl)"); done
fi

mkdir -p build/edge
changed=0
for n in "${names[@]}"; do
  "$binary" --edge "notes/edge-inputs/$n.jsonl" > "build/edge/$n.out" 2> "build/edge/$n.err"
  if [ $update = 1 ]; then
    cp "build/edge/$n.out" "notes/edge-inputs/before/$n.out"
  elif ! diff -q "notes/edge-inputs/before/$n.out" "build/edge/$n.out" > /dev/null; then
    changed=1
    echo "== $n"
    diff "notes/edge-inputs/before/$n.out" "build/edge/$n.out" || true
  fi
done
[ $update = 1 ] && { echo "saved in notes/edge-inputs/before/"; exit 0; }
[ $changed = 0 ] && echo "same as the saved outputs"
exit $changed
