#!/bin/bash
# Runs the readers' test (LongyanReader --read-check, ReadCheck.swift): the block chooser's
# cases, then the real selection reader against this process's own off-screen window: a text
# view, a web page, and stand-ins for awkward apps, Preview's PDF view and a Chromium page.
# Compares with scripts/read-check-expected.txt.
#
#   scripts/read-check.sh            print what differs
#   scripts/read-check.sh --update   save this build's output
#   LONGYAN_READ_TIMES=1 .build/release/LongyanReader --read-check    with each read's time
#
# The terminal that runs it needs the Accessibility permission. It reads no app but itself and
# a second copy of itself (the "busy app"), sends no keys and leaves the clipboard alone.
# About 15 seconds.
#
# By hand, with a Chromium app open on a page of Chinese (it reads that app's window, sets
# nothing, and prints counts only): report 07's inline probe with the reader's climb beside it.
#   LONGYAN_READ_CHECK_PART=inline:com.google.Chrome .build/release/LongyanReader --read-check
set -euo pipefail
cd "$(dirname "$0")/.."
binary=.build/release/LongyanReader
[ -x "$binary" ] || { echo "no build at $binary (run swift build -c release)" >&2; exit 2; }
mkdir -p build
"$binary" --read-check > build/read-check.txt
if [ "${1:-}" = "--update" ]; then cp build/read-check.txt scripts/read-check-expected.txt; echo "updated"; exit 0; fi
diff scripts/read-check-expected.txt build/read-check.txt && echo "read check: same as expected"
