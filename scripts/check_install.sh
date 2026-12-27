#!/bin/zsh
# Installs from the DMG into a scratch folder and checks the headless Primary, a joining client, relaunch and an absent Primary.
# Uses made-up data and its own homes. Stops only what it starts.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; T="$1"; PORT="$2"; rm -rf "$T/run"; mkdir -p "$T/run/mnt" "$T/run/Applications"; cd "$T/run"
ok() { echo "PASS $1"; }; no() { echo "FAIL $1"; }; is() { if eval "$2"; then ok "$1"; else no "$1"; fi; }
VERSION="$(sed -nE 's/.*static let version = "([^"]+)".*/\1/p' "$ROOT/Sources/NuzevaCore/Core.swift" | head -1)"
hdiutil attach -nobrowse -readonly -mountpoint mnt "$ROOT/dist/Nuzeva-$VERSION.dmg" >/dev/null 2>&1; cp -R mnt/Nuzeva.app Applications/; hdiutil detach mnt >/dev/null 2>&1
N="$T/run/Applications/Nuzeva.app/Contents/Helpers/nuzeva"; is "app from the DMG verifies" 'codesign --verify --deep --strict Applications/Nuzeva.app'
P() { NUZEVA_HOME="$T/run/p" "$N" "$@"; }; C() { NUZEVA_HOME="$T/run/c" "$N" "$@"; }
P start --port $PORT --data "$T/run/pdata" --name "Check Primary" > start.txt 2>&1; is "headless Primary starts fresh" 'grep -q "Pairing code" start.txt'
P pair > pair.txt; CODE=$(sed -nE 's/.*Pairing code +([0-9]{3}) ([0-9]{3}).*/\1\2/p' pair.txt); is "pair prints a six-digit code" '[ ${#CODE} -eq 6 ]'; is "pair prints the port" 'grep -q "Port  *$PORT" pair.txt'; is "pair prints a fingerprint" 'grep -q "Fingerprint" pair.txt'
P start > again.txt 2>&1; is "a second start does not run twice" 'grep -q "Already running" again.txt'
C join 127.0.0.1 --port $PORT --code 000000 --data "$T/run/cdata" --name "Check Client" > bad.txt 2>&1; is "a wrong code is refused" '[ $? -ne 0 ] || ! grep -q Linked bad.txt'
CODE=$(P pair | sed -nE 's/.*Pairing code +([0-9]{3}) ([0-9]{3}).*/\1\2/p'); C join 127.0.0.1 --port $PORT --code $CODE --data "$T/run/cdata" --name "Check Client" > join.txt 2>&1; cat join.txt; is "client joins with the code" 'grep -q "Linked to Check Primary" join.txt'
sums() { (cd "$1" && find . -name '*.md' -type f -not -path './.*' -exec shasum -a 256 {} + | sort -k2 | shasum -a 256); }
PV=$(P status | sed -nE 's/^Vault +//p'); CV=$(C status | sed -nE 's/^Vault +//p'); is "client has the same notes" '[ "$(sums "$PV")" = "$(sums "$CV")" ]'
is "devices lists both" '[ $(P devices | grep -c "Check") -eq 2 ]'
C start --port $((PORT+1)) > cstart.txt 2>&1; sleep 2; echo "from the Primary" > "$PV/00 Inbox/P1.md"; for i in {1..60}; do [ -f "$CV/00 Inbox/P1.md" ] && break; sleep 1; done; is "a new note reaches the client in $i s" '[ -f "$CV/00 Inbox/P1.md" ]'
P stop; sleep 1; echo "alone" > "$CV/00 Inbox/C1.md"; sleep 3; is "client keeps running with the Primary away" 'C status | grep -q "headless, process"'
P start --port $PORT > restart.txt 2>&1; is "Primary starts again with its data" 'P status | grep -q "Macs  *2"'; for i in {1..120}; do [ -f "$PV/00 Inbox/C1.md" ] && break; sleep 1; done; is "the offline note arrives after $i s" '[ -f "$PV/00 Inbox/C1.md" ]'
P stop; C stop; is "both stop" '! P status | grep -q "headless, process" && ! C status | grep -q "headless, process"'
P start --login --port $PORT > login.txt 2>&1; is "login item starts it" 'P status | grep -q "At login  *yes"'; is "the login item is a per-user LaunchAgent" '[ -f ~/Library/LaunchAgents/com.nuzeva.primary.plist ]'; P stop; is "stop removes the login item" '[ ! -f ~/Library/LaunchAgents/com.nuzeva.primary.plist ]'
