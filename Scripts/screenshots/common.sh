#!/bin/bash
# Shared by capture.sh and tour.sh: where things are, and how the app is
# started so that nothing of the user's own reaches a public screenshot.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
TOOLS="$HERE/tools"
BUILT="$ROOT/.build/screenshot-tools"
APP="$ROOT/.build/GitHubMonitor.app"
SHOTS="$ROOT/Docs/screenshots"

# The Swift helpers are compiled once and kept in .build, which is
# already ignored. They are tiny; building them costs a second.
build_tools() {
  mkdir -p "$BUILT"
  local name
  for name in windows crop gif point; do
    if [ ! -x "$BUILT/$name" ] || [ "$TOOLS/$name.swift" -nt "$BUILT/$name" ]; then
      swiftc -O -o "$BUILT/$name" "$TOOLS/$name.swift"
    fi
  done
}

# The brief the Full review tab shows must be the app's own default, never
# whatever this machine has in it. Read from the source so it cannot go
# stale the next time the default is reworded.
default_brief() {
  python3 - "$ROOT/Sources/GitHubMonitorKit/Service/FullReview.swift" <<'PY'
import re, sys

src = open(sys.argv[1], encoding='utf-8').read()
body = src.split('public static let defaultBrief = """', 1)[1].split('"""', 1)[0]
# Swift strips the closing delimiter's indentation; a trailing \ joins lines.
lines = [l[8:] if l.startswith(' ' * 8) else l.strip() for l in body.split('\n')][1:-1]
out, buf = [], ''
for line in lines:
    if line.endswith('\\'):
        buf += line[:-1]
    else:
        out.append(buf + line)
        buf = ''
text = '\n'.join(out)
for name, value in re.findall(r'public static let (most\w+) = (\d+)', src):
    text = text.replace('\\(%s)' % name, value)
print(text, end='')
PY
}

# The commit the sample's review is of, read for the same reason.
sample_commit() {
  sed -n 's/.*headOf482 = "\([0-9a-f]*\)".*/\1/p' \
    "$ROOT/Sources/GitHubMonitorKit/Model/SampleData.swift"
}

# Every launch: the seeded lists rather than this machine's own, no learned
# voice, and the default brief. Anything else would put somebody's private
# repository names on a public page.
#
# And how a diff is read, so a picture does not depend on what the person
# taking it last chose. Written as property list fragments where the app
# reads a number or a switch: a bare word would reach it as text.
OVERRIDES=(
  -savedLists "" -fullReviewVoice ""
  -AppleLanguages "(en)" -AppleLocale en_US -AppleShowScrollBars WhenScrolling
  -diffPaging oneFile -diffLayout unified
  -diffFontSize "<real>12</real>"
  -showsDiffInspector "<true/>" -showsDiffLineNumbers "<true/>"
  -showsBlame "<false/>" -hidesWhitespaceChanges "<false/>"
  -diffSidebarWidth "<real>300</real>" -diffInspectorWidth "<real>330</real>"
)
launch() {
  pkill -f 'GitHubMonitor.app/Contents/MacOS' >/dev/null 2>&1 || true
  sleep 1
  open -n -a "$APP" --args --sample --theme "${THEME:-dark}" \
    "${OVERRIDES[@]}" -fullReviewBrief "$BRIEF" "$@"
  # A slow machine takes far longer to put its first window up.
  local waited=0
  until "$BUILT/windows" "GitHub Monitor" | awk -F'\t' '$4 != "" { found = 1 } END { exit !found }' \
      || [ "$waited" -ge 60 ]; do
    sleep 1; waited=$((waited + 1))
  done
  sleep 6
  "$BUILT/windows" "GitHub Monitor"
}

press() { osascript "$TOOLS/press2.applescript" "$@" >/dev/null; sleep 1.5; }
# Parks the keyboard focus on a container that draws no ring, so a capture
# shows the window as it looks when nobody is tabbing through it.
focus() { osascript "$TOOLS/defocus.applescript" "$1" "${2:-AXScrollArea}" >/dev/null; sleep 1.4; }
front() {
  osascript -e 'tell application "System Events" to tell process "GitHubMonitor" to set frontmost to true' \
    >/dev/null 2>&1 || true
  sleep 0.8
}
down() { osascript -e 'tell application "System Events" to key code 125' >/dev/null 2>&1 || true; sleep 0.5; }
# choose <menu> <item>: by the menu bar, for what only a key does.
choose() {
  osascript -e "tell application \"System Events\" to tell process \"GitHubMonitor\" to click menu item \"$2\" of menu \"$1\" of menu bar item \"$1\" of menu bar 1" >/dev/null
  sleep 1.2
}
