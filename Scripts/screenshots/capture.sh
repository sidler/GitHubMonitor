#!/bin/bash
# capture.sh <light|dark>
#
# Takes every screenshot Docs/screenshots and the project page use, in one
# theme, from the sample data. Both themes run the same steps, so each pair
# shows the same thing and the page can swap them by media query.
#
# Read Scripts/screenshots/README.md before changing anything here: most of
# what looks arbitrary is working around something.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

THEME="${1:-}"
case "$THEME" in
  light | dark) ;;
  *) echo "usage: capture.sh <light|dark>" >&2; exit 2 ;;
esac
export THEME
[ -d "$APP" ] || { echo "no $APP — run 'make bundle' first" >&2; exit 1; }

build_tools
BRIEF="$(default_brief)"
# Where "matches" stands in the window of UserFilter.php, on the screen.
MATCHES="621 762"
OUT="$SHOTS/$THEME"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# shot <window-title-substring> <out.png> [width height] [tab-presses]
shot() {
  local title="$1" out="$2" w="${3:-}" h="${4:-}" tabs="${5:-0}" id i=0
  if [ -n "$w" ]; then
    osascript <<EOS >/dev/null 2>&1 || true
tell application "System Events" to tell process "GitHubMonitor"
  repeat with win in windows
    if name of win contains "$title" then
      set position of win to {80, 80}
      set size of win to {$w, $h}
    end if
  end repeat
end tell
EOS
    sleep 1.2
  fi
  front
  while [ "$i" -lt "$tabs" ]; do
    osascript -e 'tell application "System Events" to key code 48' >/dev/null 2>&1 || true
    i=$((i + 1))
  done
  id=$("$BUILT/windows" "GitHub Monitor" | grep -F "$title" | head -1 | cut -f1)
  if [ -z "$id" ]; then
    echo "no window matching '$title'; on screen:" >&2
    "$BUILT/windows" "GitHub Monitor" >&2
    exit 1
  fi
  screencapture -x -o -l"$id" "$out"
  echo "  $(basename "$out")"
}

# The nameless window on screen is whatever popover is open. With
# from_the_top, the frame starts at the top of the screen so the menu bar
# comes with it. Either way the width is the popover's own, with no margin:
# a margin is desktop, and whatever happens to be lying on it — another
# app's window, a notification — lands in the picture.
panel() {
  local out="$1" top="${2:-}" line geo x rest y wh w h
  line=$("$BUILT/windows" "GitHub Monitor" | awk -F'\t' '$4 == ""' | head -1)
  geo=$(printf '%s' "$line" | cut -f3)
  x=${geo%%,*}; rest=${geo#*,}; y=${rest%% *}
  wh=${rest#* }; w=${wh%%x*}; h=${wh##*x}
  [ -n "$x" ] || { echo "no popover on screen" >&2; return 1; }
  if [ -n "$top" ]; then
    screencapture -x -o -R "$x,0,$w,$((y + h))" "$out"
  else
    screencapture -x -o -R "$x,$y,$w,$h" "$out"
  fi
  echo "  $(basename "$out")"
}

echo "== the review: unified, side by side, the full review's panel, the conversation =="
launch --open reviews --diff UserFilter.php >/dev/null
sleep 3; front
press "#482" "Unified"
focus "#482"
shot "#482" "$OUT/review.png" 1400 880
press "#482" "Side by side"
shot "#482" "$OUT/side-by-side.png" 1400 880
press "#482" "Unified"
press "#482" "Show what the full review did"
panel "$OUT/fullreview-run.png"
press "#482" "Show what the full review did"
# the conversation is the tree's first entry; UserFilter.php is the fourth
for _ in 1 2 3; do press "#482" "The file before this one"; done
focus "#482"
shot "#482" "$OUT/conversation.png" 1400 880

echo "== who wrote each line, and the block that moved =="
launch --open reviews --diff SessionFilter.php >/dev/null
sleep 3; front
press "#482" "Who wrote each line"
focus "#482"
# Taller, for the moved method at the end of the file.
shot "#482" "$OUT/blame.png" 1400 1060
press "#482" "Who wrote each line"

echo "== a name looked up, and a file opened by its name =="
"$HERE/fixture-clone.sh" "$WORK/repos" "$(sample_commit)"
launch --open reviews --diff UserFilter.php -fullReviewRoot "$WORK/repos" >/dev/null
sleep 3; front
focus "#482"
shot "#482" "$WORK/unused.png" 1400 880
# "matches" on line 16. Only the picture says where that is: look at it
# again when anything above that line changes.
"$BUILT/point" $MATCHES command
sleep 2
shot "#482" "$OUT/usages.png" 1400 880
launch --open reviews --diff UserFilter.php -fullReviewRoot "$WORK/repos" >/dev/null
sleep 3; front
shot "#482" "$WORK/unused.png" 1400 880
choose View "Open File Quickly…"
osascript -e 'tell application "System Events" to keystroke "sess"' >/dev/null
sleep 1.5
shot "#482" "$OUT/quickopen.png"

echo "== the box a remark is written in =="
launch --open reviews --diff UserFilter.php --draft >/dev/null
sleep 9; front
press "#482" "Unified"
focus "#482"
shot "#482" "$WORK/remark-window.png" 1400 880
"$BUILT/crop" "$WORK/remark-window.png" "$OUT/remark.png" 312 205 740 205 1400 >/dev/null
echo "  remark.png"

echo "== the window, and the label picker over it =="
launch --open reviews --inspect 482 >/dev/null
sleep 5
shot "Reviews Requested" "$OUT/window.png" 1320 840
press "Reviews Requested" "Add or remove labels"
shot "Reviews Requested" "$OUT/labels.png" 1320 840

echo "== an issue: its board, and what is under it =="
launch --open issues >/dev/null
sleep 4; front
# The epic is the last of the five.
down; down; down; down; down; sleep 1.5
shot "My Issues" "$WORK/issues.png" 1320 840
"$BUILT/crop" "$WORK/issues.png" "$OUT/subissues.png" 920 0 400 600 1320 >/dev/null
echo "  subissues.png"

echo "== settings: the lists, and the full review =="
launch --open settings:lists >/dev/null
sleep 4; front
down; sleep 1.5
shot "Settings" "$OUT/lists.png" 1060 760
launch --open settings:fullReview >/dev/null
sleep 4
shot "Settings" "$OUT/fullreview.png" 1060 1000

echo "== the charts =="
launch --open myTrends >/dev/null
sleep 4
shot "Trends" "$OUT/trends.png" 1320 840
launch --open dashboard >/dev/null
sleep 4
shot "Workload" "$OUT/workload.png" 1320 840

echo "== the menu bar and the popover under it =="
# Located and captured in one run: the popover closes the moment anything
# else takes focus, so this cannot be split across two shell invocations.
pkill -f 'GitHubMonitor.app/Contents/MacOS' >/dev/null 2>&1 || true
sleep 1
open -n -a "$APP" --args --sample --theme "$THEME" "${OVERRIDES[@]}" --open popover
sleep 4
panel "$OUT/menubar.png" from_the_top || echo "  menubar.png not taken — try again" >&2

pkill -f 'GitHubMonitor.app/Contents/MacOS' >/dev/null 2>&1 || true
echo "== done: $OUT =="
