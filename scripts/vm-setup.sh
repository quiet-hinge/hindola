#!/bin/sh
# Installs the current Hindola build and the test driver into the test VM and
# grants them Accessibility, event posting and screen capture (the VM image
# has System Integrity Protection off, so TCC can be written directly).
# Usage: scripts/vm-setup.sh [vm-name]
set -eu
VM=${1:-hindola-vm}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SHARE="$ROOT/build/vm-share"
mkdir -p "$SHARE/results" "$ROOT/build/vm-stage"
rm -rf "$ROOT/build/vm-stage/"*
ditto "$ROOT/build/dd/Build/Products/Release/Hindola.app" "$ROOT/build/vm-stage/Hindola.app"
swiftc -O -target arm64-apple-macos13 -o "$ROOT/build/vm-stage/driver" "$ROOT/Tests/VM/driver.swift"
# Stream the files in: the shared folder's view can lag behind the host.
tar -C "$ROOT/build/vm-stage" -czf - . | tart exec -i "$VM" /bin/sh -c 'rm -rf /tmp/hindola-stage && mkdir -p /tmp/hindola-stage && tar -xzf - -C /tmp/hindola-stage'

tart exec "$VM" /bin/sh -c '
set -e
S=/tmp/hindola-stage
open -g "hindola://quit" 2>/dev/null || true
sleep 2
pkill -x Hindola 2>/dev/null || true   # an older build without the quit link
sleep 1
sudo rm -rf /Applications/Hindola.app
sudo ditto "$S/Hindola.app" /Applications/Hindola.app
sudo install -m 755 "$S/driver" /usr/local/bin/hindola-driver
DB="/Library/Application Support/com.apple.TCC/TCC.db"
grant() { sudo sqlite3 "$DB" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('"'"'$1'"'"', '"'"'$2'"'"', $3, 2, 4, 1, 0);"; }
grant kTCCServiceAccessibility com.avisekdas.hindola 0
for c in /usr/local/bin/hindola-driver /opt/homebrew/bin/tart-guest-agent; do
  for s in kTCCServiceAccessibility kTCCServicePostEvent kTCCServiceScreenCapture kTCCServiceListenEvent; do grant $s $c 1; done
done
# Let the test harness script the apps it opens (Apple Events).
for t in com.apple.TextEdit com.apple.Safari com.apple.Terminal com.apple.finder com.apple.systemevents com.avisekdas.hindola com.apple.Notes com.apple.iCal; do
  sudo sqlite3 "$DB" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags, indirect_object_identifier_type, indirect_object_identifier) VALUES ('"'"'kTCCServiceAppleEvents'"'"', '"'"'/opt/homebrew/bin/tart-guest-agent'"'"', 1, 2, 4, 1, 0, 0, '"'"'$t'"'"');"
done
pkill -x osascript 2>/dev/null || true
pkill -x UserNotificationCenter 2>/dev/null || true
sudo killall tccd 2>/dev/null || true
defaults write com.avisekdas.hindola welcomed -bool true
# The test harness drives Hindola through hindola:// links, which are off by default.
mkdir -p ~/Library/Application\ Support/Hindola
F=~/Library/Application\ Support/Hindola/settings.json
[ -f "$F" ] || echo "{}" > "$F"
python3 -I -c "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d[\"allowURLControl\"]=True; json.dump(d,open(p,\"w\"))" "$F"
echo "driver trusted (ax, post, capture):"; hindola-driver trusted
'
