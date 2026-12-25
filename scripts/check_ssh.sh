#!/bin/zsh
# Checks "nuzeva push" against a throwaway SSH server on 127.0.0.1, run by this user with its own keys. Changes no SSH settings.
# The remote install goes to ~/Applications of this user; an existing Nuzeva.app there stops the check.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; S="$1/ssh"; SP="$2"; PORT="$3"; [ -e ~/Applications/Nuzeva.app ] && { echo "Nuzeva is already in ~/Applications; not touching it"; exit 2; }
rm -rf "$S"; mkdir -p "$S"; chmod 700 "$S"; ssh-keygen -q -t ed25519 -N '' -f "$S/host"; ssh-keygen -q -t ed25519 -N '' -f "$S/user"; cp "$S/user.pub" "$S/allowed"; chmod 600 "$S/allowed"
printf '%s\n' "ListenAddress 127.0.0.1" "Port $SP" "HostKey $S/host" "AuthorizedKeysFile $S/allowed" "PasswordAuthentication no" "KbdInteractiveAuthentication no" "UsePAM no" "PidFile $S/pid" "StrictModes no" > "$S/conf"
/usr/sbin/sshd -D -f "$S/conf" -E "$S/log" & D=$!; sleep 1; echo "[127.0.0.1]:$SP $(cut -d' ' -f1,2 "$S/host.pub")" > "$S/known"
"$ROOT/dist/Nuzeva.app/Contents/Helpers/nuzeva" push "$(id -un)@127.0.0.1" --ssh-port $SP --identity "$S/user" --known-hosts "$S/known" --home "$S/home" --name "Remote Primary" 2>&1 | tee "$S/out0"
R() { ssh -p $SP -i "$S/user" -o IdentitiesOnly=yes -o UserKnownHostsFile="$S/known" -o BatchMode=yes "$(id -un)@127.0.0.1" "env NUZEVA_HOME='$S/home' ~/Applications/Nuzeva.app/Contents/Helpers/nuzeva $1"; }
R "start --port $PORT --data '$S/data' --name 'Remote Primary'" > "$S/out1" 2>&1; grep -q "Pairing code" "$S/out1" && echo "PASS started headless over SSH"; R pair > "$S/out2"; grep -E "Pairing code|Port|Fingerprint|Service" "$S/out2" | sed -E 's/[0-9]{3} [0-9]{3}$/(six digits)/'
sleep 2; R status; "$ROOT/dist/Nuzeva.app/Contents/Helpers/nuzeva" push "$(id -un)@127.0.0.1" --ssh-port $SP --identity "$S/user" --known-hosts "$S/known" --home "$S/home" | tail -1 | cut -c1-60; echo "(second push replaces the app: exit $?)"
R stop; codesign --verify --deep --strict ~/Applications/Nuzeva.app && echo "PASS remote copy verifies"; xattr ~/Applications/Nuzeva.app | grep -c quarantine
kill $D; rm -rf ~/Applications/Nuzeva.app "$S"; echo "cleaned"
