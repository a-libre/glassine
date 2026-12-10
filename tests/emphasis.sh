#!/usr/bin/env bash
# Editor/Emphasis.swift checked on its own: the pairing of * and _ against
# the cases in tests/emphasis-check.swift. No app, no window.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(getconf DARWIN_USER_TEMP_DIR)glassine-emphasis-check"
mkdir -p "$OUT"
cp tests/emphasis-check.swift "$OUT/main.swift"
swiftc -O -o "$OUT/check" Sources/Glassine/Editor/Emphasis.swift "$OUT/main.swift"
"$OUT/check"
