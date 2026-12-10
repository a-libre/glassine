#!/usr/bin/env bash
# The inline-mark keys (⌘B, ⌘I, strikethrough, code, chip) run through the
# app itself on a page of cases — a stretch selected, a key, what the lines
# should come to (tests/marks.py). From the direct build, on a temp library;
# the window comes up without taking the keyboard.
#   tests/marks.sh   → the cases that failed, or "marks: all N cases pass"
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/build/Glassine.app"
LIB=/tmp/glassine-shot-library-marks
T="$(getconf DARWIN_USER_TEMP_DIR)glassine-shots"
pkill -f "$APP/Contents/MacOS/Glassine" 2>/dev/null || true
rm -rf "$LIB"; mkdir -p "$LIB" "$T"; : > "$T/log.txt"; rm -f "$T/marks.png" "$T/marks.png.status"
script=$(python3 tests/marks.py write "$LIB/Marks.md" 2> "$T/marks-delay.txt")
delay=$(cat "$T/marks-delay.txt")
json='{"fontSize":15,"columnWidth":680,"sidebarVisible":false,"typewriterMode":false,"focusMode":false,"themeID":"dusk","appearanceMode":"fixed","hideSyntax":false,"libraryPath":"'"$LIB"'","lastOpenedDocument":"Marks.md","tourSeen":true}'
b64=$(printf '%s' "$json" | base64 | tr -d '\n')
open -n "$APP" --args -glassine.shoot marks.png -glassine.launchWindow 1000x1200 -glassine.shootDelay "$delay" -glassine.launchSettings "$b64" -glassine.shootScript "$script"
w=0; until [[ -f "$T/marks.png.status" ]]; do sleep 0.5; w=$((w+1)); (( w > 80 )) && { echo "no status"; exit 1; }; done
mkdir -p dist/preview
sips -Z 1200 -s format jpeg -s formatOptions 85 "$T/marks.png" --out dist/preview/marks.jpg >/dev/null
python3 tests/marks.py check "$LIB/Marks.md"
