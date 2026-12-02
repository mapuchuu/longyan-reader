#!/bin/bash
# Runs the readers' test (LongyanReader --read-check, ReadCheck.swift): the real selection
# reader against this process's own off-screen window, a text view, a web page and stand-ins
# for awkward apps. Compares with scripts/read-check-expected.txt.
#
#   scripts/read-check.sh            print what differs
#   scripts/read-check.sh --update   save this build's output
#
# The terminal that runs it needs the Accessibility permission. It reads no other app, sends
# no keys and leaves the clipboard alone. About 15 seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
binary=.build/release/LongyanReader
[ -x "$binary" ] || { echo "no build at $binary (run swift build -c release)" >&2; exit 2; }
mkdir -p build
"$binary" --read-check > build/read-check.txt
if [ "${1:-}" = "--update" ]; then cp build/read-check.txt scripts/read-check-expected.txt; echo "updated"; exit 0; fi
diff scripts/read-check-expected.txt build/read-check.txt && echo "read check: same as expected"
