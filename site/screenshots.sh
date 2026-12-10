#!/usr/bin/env bash
# The pictures in the README and in the manual, taken by the direct build of
# itself against a temporary copy of the showcase library.
#
#   ./build.sh && site/screenshots.sh            # the ones it takes itself
#   ONLY=writing site/screenshots.sh              # one of them
#   FORCE=1 site/screenshots.sh                   # the six by-hand ones too, as stand-ins
#   NOKEYS=1 site/screenshots.sh                  # all but the two that take the keyboard
#
# Each picture is one launch with everything on the command line — settings,
# view, caret, a selection or a slash — and a picture of the app's own window.
# A look draws its folds of colour inside the window, so the window alone is the
# whole picture: nothing beneath it is captured, and macOS has no notice to show.
# Two of the pictures (writing, slash) need the caret's company and bring the
# window to the front, so keep your hands off the keyboard while those two are
# taken; the rest leave the keyboard where it is.
#
# Six of the pictures (editor, review, library, daily, caret, backdrops) are the
# landing page's as well, and that set is taken by hand in Glassine Demo and
# brought in by site/from-store-shots.sh — to site/, docs/screenshots/ and
# docs/site/images/ at once. This script leaves those six alone unless FORCE=1,
# and then writes its own stand-ins for the README and the manual only: nothing
# here ever writes to site/.
#
# Output: 1440×900 JPEGs in docs/screenshots/ and docs/site/images/.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="$PWD/build/Glassine.app"
BIN="$APP/Contents/MacOS/Glassine"
SRC="$PWD/docs/appstore/library"
LIB=/tmp/glassine-site/Glassine      # the folder's name shows in the sidebar's footer
T="$(getconf DARWIN_USER_TEMP_DIR)glassine-shots"
OUT="$PWD/dist/site-shots"
WINDOW="1440x900"

[[ -x "$BIN" ]] || { echo "No build. Run ./build.sh first." >&2; exit 1; }
pkill -f "$BIN" 2>/dev/null || true

# --- The library, with today's dates filled in ------------------------------------------------
rm -rf "$(dirname "$LIB")"; mkdir -p "$LIB/Daily" "$LIB/Images"
cp -R "$SRC"/Essays "$SRC"/Notes "$SRC"/Ideas "$LIB"/
for f in "$SRC"/Daily/*.md; do
  ago=$(basename "$f" .md)
  title=$(date -v-"${ago}"d "+%A, %B %e, %Y" | sed 's/  */ /g')
  sed "s/{{DATE}}/$title/" "$f" > "$LIB/Daily/$title.md"
  touch -t "$(date -v-"${ago}"d "+%Y%m%d1400")" "$LIB/Daily/$title.md"
done
# Two pages the showcase library does not have, for the pictures of a table
# and of a picture on the page. They live in this temporary copy only.
cat > "$LIB/Notes/Reading Log.md" <<'DOC'
# Reading Log

#books #autumn

Kept beside the reading list: what was finished, and what it was like.

| Book | Author | Pages |
| --- | --- | ---: |
| The Peregrine | J. A. Baker | 191 |
| Pilgrim at Tinker Creek | Annie Dillard | 290 |

| Read | In a sentence |
| --- | --- |
| *The Peregrine* | Ten winters of watching peregrines, written as if they were one. |
| *Pilgrim at Tinker Creek* | A year beside a creek in Virginia, looked at until it gives something back. |

Next: *The Writing Life*, then a long walk.
DOC
cp site/film-poster.jpg "$LIB/Images/the-glass-at-four.jpg"
cat > "$LIB/Notes/The Glass at Four.md" <<'DOC'
# The Glass at Four

#glassine #launch

One of the afternoon's screenshots, pasted here before it goes to the store page.

![The first line of the essay, at four](../Images/the-glass-at-four.jpg)

The light comes in sideways then, and the folds behind the page turn from slate to violet.
DOC
# A date token written as {{TOKEN}} or {{TOKEN-n}} is today, or n days ago.
token() { date -v-"${1:-0}"d "+%B %e, %Y" | sed 's/  */ /g'; }
find "$LIB" -name '*.md' -print0 | while IFS= read -r -d '' f; do
  grep -q '{{TOKEN' "$f" || continue
  sed -i '' "s/{{TOKEN}}/$(token 0)/g" "$f"
  for n in $(seq 1 30); do sed -i '' "s/{{TOKEN-$n}}/$(token "$n")/g" "$f"; done
done
i=0
for rel in "Ideas/Names for the Boat.md" "Notes/Reading List.md" "Ideas/Small Rituals.md" "Notes/Reading Log.md" \
           "Ideas/A Letter to September.md" "Notes/The Glass at Four.md" "Notes/Launch Checklist.md" \
           "Notes/Field Notes.md" "Essays/On Writing Slowly.md"; do
  touch -t "$(date -v-$((9 - i))H "+%Y%m%d%H%M")" "$LIB/$rel"; i=$((i + 1))
done
mkdir -p "$OUT" "$T"; : > "$T/log.txt"

offset_of() {
  # perl rather than swift: a shell script should not wait on Xcode's licence.
  perl -CSDA -Mutf8 -e '
    local $/; open my $f, "<:encoding(UTF-8)", $ARGV[0] or exit; my $t = <$f>;
    my $i = index($t, $ARGV[1]); if ($i < 0) { print 0; exit }
    my $n = 0; for my $c (split //, substr($t, 0, $i)) { $n += ord($c) > 0xFFFF ? 2 : 1 } print $n' "$1" "$2"
}

# The six the landing page shares: by hand, unless FORCE=1 (see the top).
HAND="editor review library daily caret backdrops"

# shot <name> <settings json> [view: review|daily|-] [caret] [settle seconds] [extra args…]
shot() {
  local name=$1 json=$2 view=${3:-} caret=${4:-} settle=${5:-3}
  shift 5 2>/dev/null || shift $#
  [[ -n "${ONLY:-}" && "$ONLY" != "$name" ]] && return 0
  [[ " $HAND " == *" $name "* && -z "${FORCE:-}" ]] && { echo "- $name: by hand (FORCE=1 for a stand-in)"; return 0; }
  if [[ -n "${NOKEYS:-}" ]]; then
    case " $* " in *" -glassine.shootSelect "*|*" -glassine.shootSlash "*) echo "- $name: takes the keyboard (run without NOKEYS=1)"; return 0 ;; esac
  fi
  local args=(-glassine.shoot "$name.png" -glassine.launchWindow "$WINDOW" -glassine.shootDelay "$settle"
              -glassine.launchSettings "$(printf '%s' "$json" | base64 | tr -d '\n')")
  [[ -n "$view" && "$view" != "-" ]] && args+=(-glassine.launchView "$view")
  [[ -n "$caret" ]] && args+=(-glassine.launchCaret "$caret")
  args+=("$@")
  rm -f "$T/$name.png" "$T/$name.png.status"
  open -n "$APP" --args "${args[@]}"
  local w=0
  until [[ -f "$T/$name.png.status" ]]; do sleep 0.5; w=$((w + 1)); (( w > 120 )) && { echo "$name: no status" >&2; exit 1; }; done
  local status; status=$(cat "$T/$name.png.status")
  [[ "$status" == "ok" ]] || { echo "$name: $status" >&2; exit 1; }
  while pgrep -f "$BIN" >/dev/null; do sleep 0.25; done
  for dir in docs/screenshots docs/site/images; do
    [[ -f "$dir/$name.jpg" ]] && chmod u+w "$dir/$name.jpg"
    sips -z 900 1440 -s format jpeg -s formatOptions 88 "$T/$name.png" --out "$dir/$name.jpg" >/dev/null
  done
  cp "$T/$name.png" "$OUT/$name.png"
  echo "* $name"
}

# What a built-in look comes to in the settings (App/Look.swift): a theme, the
# folds behind it, and for Linen its own frost and grain.
look() {
  case "$1" in
    softsky)   echo '"themeID":"midnight","backdrop":"softsky"' ;;
    slate)     echo '"themeID":"graphite","backdrop":"slate"' ;;
    deepwater) echo '"themeID":"ocean","backdrop":"deepwater"' ;;
    pine)      echo '"themeID":"moss","backdrop":"pine"' ;;
    plum)      echo '"themeID":"dusk","backdrop":"plum"' ;;
    umber)     echo '"themeID":"sepia-night","backdrop":"umber"' ;;
    linen)     echo '"themeID":"paper","backdrop":"linen","backdropFrost":0.35,"backdropGrain":0.06' ;;
    *) echo "no such look: $1" >&2; exit 1 ;;
  esac
}

# No key twice in one picture's settings: what differs from picture to picture
# (the sidebar, the modes, the look, the document) is said by each.
base='"fontSize":19,"columnWidth":720,"sidebarWidth":270,"expandedFolders":["*documents","Essays","Notes"],"starred":["Essays/On Writing Slowly.md","Notes/Launch Checklist.md"],"showCounter":true,"appearanceMode":"fixed","tourSeen":true,"libraryPath":"'"$LIB"'"'
side='"sidebarVisible":true'
plain='"typewriterMode":false,"focusMode":false'
ESSAY="$LIB/Essays/On Writing Slowly.md"
NOTES="$LIB/Notes/Field Notes.md"
TOP=$(offset_of "$ESSAY" "Most tools for writing")
MID=$(offset_of "$ESSAY" "A slow writer reads")
SEL=$(offset_of "$NOTES" "for the record")
BLANK=$(( $(offset_of "$NOTES" "Next week") - 1 ))
LOG=$(offset_of "$LIB/Notes/Reading Log.md" "Next:")
GLASS=$(offset_of "$LIB/Notes/The Glass at Four.md" "The light comes")

shot editor  '{'"$base"','"$side"','"$plain"','"$(look softsky)"',"lastOpenedDocument":"Essays/On Writing Slowly.md"}' - "$TOP" 4
shot focus   '{'"$base"','"$side"',"typewriterMode":true,"focusMode":true,"focusDimming":0.35,'"$(look plum)"',"lastOpenedDocument":"Essays/On Writing Slowly.md"}' - "$MID" 4
shot review  '{'"$base"','"$plain"','"$(look softsky)"',"sidebarVisible":false,"reviewStyle":"bookDark","lastOpenedDocument":"Essays/On Writing Slowly.md"}' review "" 8
shot library '{'"$base"','"$side"','"$plain"','"$(look plum)"',"lastOpenedDocument":null}' - "" 5
shot daily   '{'"$base"','"$side"','"$plain"','"$(look pine)"',"lastOpenedDocument":"Essays/On Writing Slowly.md"}' daily "" 5
shot light   '{'"$base"','"$side"','"$plain"','"$(look linen)"',"lastOpenedDocument":"Notes/Launch Checklist.md"}' - "" 4
shot writing '{'"$base"','"$side"','"$plain"',"hideSyntax":true,'"$(look slate)"',"lastOpenedDocument":"Notes/Field Notes.md"}' - "$SEL" 4 -glassine.shootSelect "$SEL,14"
shot slash   '{'"$base"','"$side"',"typewriterMode":true,"focusMode":false,"hideSyntax":true,'"$(look deepwater)"',"lastOpenedDocument":"Notes/Field Notes.md"}' - "$BLANK" 4 -glassine.shootSlash 1
# A table as the editor draws it, a picture on the page, and the open pages fanned out.
shot tables  '{'"$base"','"$side"','"$plain"','"$(look softsky)"',"lastOpenedDocument":"Notes/Reading Log.md"}' - "$LOG" 4
shot images  '{'"$base"','"$side"','"$plain"','"$(look umber)"',"lastOpenedDocument":"Notes/The Glass at Four.md"}' - "$GLASS" 5
shot pages   '{'"$base"','"$side"','"$plain"','"$(look softsky)"',"lastOpenedDocument":"Essays/On Writing Slowly.md","openPages":["Essays/On Writing Slowly.md","Notes/Field Notes.md","Notes/Reading Log.md","Ideas/Small Rituals.md","Notes/Launch Checklist.md"]}' - "$TOP" 5 -glassine.shootScript "1.2:step:fwd"
# Settings over the page: the Caret section with its specimen, Look with its
# tiles, and Library with sync connected — to a folder standing in for a
# repository (-glassine.syncDemo), so no token is needed.
shot caret     '{'"$base"','"$side"','"$plain"','"$(look softsky)"',"lastOpenedDocument":"Essays/On Writing Slowly.md"}' - "$TOP" 5 -glassine.launchView settings:caret
shot backdrops '{'"$base"','"$side"','"$plain"','"$(look softsky)"',"lastOpenedDocument":"Essays/On Writing Slowly.md"}' - "$TOP" 5 -glassine.launchView settings:look
rm -rf /tmp/glassine-syncdemo; mkdir -p /tmp/glassine-syncdemo
shot sync      '{'"$base"','"$side"','"$plain"','"$(look deepwater)"',"lastOpenedDocument":"Essays/On Writing Slowly.md"}' - "$TOP" 7 -glassine.launchView settings:library -glassine.syncDemo /tmp/glassine-syncdemo
rm -rf /tmp/glassine-syncdemo

rm -rf "$(dirname "$LIB")"
echo "* Done: pictures in docs/screenshots/ and docs/site/images/"
