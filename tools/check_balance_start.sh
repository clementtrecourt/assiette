#!/usr/bin/env bash
# Demo mode sets its own plan, so screenshots cannot tell whether a real first launch starts the
# weekly balance. Run after a launch without -demo. Usage: tools/check_balance_start.sh <sim-udid>
set -euo pipefail
# The app's own file: `defaults` run in the simulator reads outside the app's container.
prefs="$(xcrun simctl get_app_container "$1" app.assiette.ios data)/Library/Preferences/app.assiette.ios.plist"
for _ in $(seq 20); do
  if [ -f "$prefs" ]; then
    found=$(python3 -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); print("plan:", d.get("plan.data", b"").decode(), "keys:", sorted(d))' "$prefs")
    case "$found" in *carrySince*) echo "balance started: $found"; exit 0 ;; esac
  else
    found="no preferences file"
  fi
  sleep 3
done
echo "the weekly balance has no start after a real launch: $found" >&2
exit 1
