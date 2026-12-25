#!/bin/zsh
# capture.sh APP HOME OUT THEME SIZE [TAB ...]: opens the app on each tab and saves a picture of its real window.
set -uo pipefail
APP="$1"; NH="$2"; OUT="$3"; THEME="$4"; SIZE="$5"; shift 5; TABS=("$@"); [ $# -gt 0 ] || TABS=(HUD GLOBE MAP NEWS MARKETS DAY BRAIN GRAPH LIBRARY ASSISTANT SYSTEMS SETTINGS)
mkdir -p "$OUT" "$NH"; TOOL="$(dirname "$0")/window.swift"; BIN="$NH/../window-id"; [ -x "$BIN" ] || swiftc -O "$TOOL" -o "$BIN"
python3 - "$NH/ui.json" "$THEME" <<'PY'
import json,sys,os
p=sys.argv[1]; d=json.load(open(p)) if os.path.exists(p) else {}
d["theme"]=sys.argv[2]; json.dump(d,open(p,"w"))
PY
i=0
for t in $TABS; do i=$((i+1))
  env NUZEVA_HOME="$NH" NUZEVA_TAB="$t" NUZEVA_SIZE="$SIZE" NUZEVA_PORT="${NUZEVA_PORT:-48731}" "$APP/Contents/MacOS/Nuzeva" >> "$OUT/app.log" 2>&1 & P=$!
  sleep "${WAIT:-9}"; W="$("$BIN" $P)"; F="$OUT/$(printf %02d ${N:-$i})-${t:l}${NUZEVA_COLUMN:+-${${NUZEVA_COLUMN:l}// /-}}${NUZEVA_SCROLL:+-scrolled}-$THEME-$SIZE.png"
  if [ -n "$W" ]; then screencapture -x -o -l"$W" "$F" && echo "$F $(sips -g pixelWidth -g pixelHeight "$F" | awk '/pixel/{printf "%s ",$2}')"; else echo "$t: no window"; fi
  kill $P 2>/dev/null; wait $P 2>/dev/null
done
