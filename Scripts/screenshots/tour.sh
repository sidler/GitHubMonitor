#!/bin/bash
# tour.sh [light|dark] — builds Docs/screenshots/<theme>/tour.gif from the captures that
# are already there, one theme's ground under each.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

build_tools

# The tour in the README's lead: what the app is, in the order somebody
# meets it. Keep it to captures that read at 1000 points wide.
FRAMES=(window review usages fullreview-run conversation remark trends)

for theme in ${1:-light dark}; do
  ground='#ffffff'
  [ "$theme" = dark ] && ground='#0b0e16'
  paths=()
  for frame in "${FRAMES[@]}"; do
    path="$SHOTS/$theme/$frame.png"
    [ -f "$path" ] || { echo "missing $path — run capture.sh $theme first" >&2; exit 1; }
    paths+=("$path")
  done
  "$BUILT/gif" "$SHOTS/$theme/tour.gif" 1000x576 "$ground" 1.9 "${paths[@]}"
done
