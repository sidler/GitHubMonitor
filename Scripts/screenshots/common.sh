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

# The three Swift helpers are compiled once and kept in .build, which is
# already ignored. They are tiny; building them costs a second.
build_tools() {
  mkdir -p "$BUILT"
  local name
  for name in windows crop gif; do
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

# Every launch: the seeded lists rather than this machine's own, no learned
# voice, and the default brief. Anything else would put somebody's private
# repository names on a public page.
launch() {
  pkill -f 'GitHubMonitor.app/Contents/MacOS' >/dev/null 2>&1 || true
  sleep 1
  open -n -a "$APP" --args --sample --theme "${THEME:-dark}" \
    -savedLists "" -fullReviewVoice "" -fullReviewBrief "$BRIEF" "$@"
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
