#!/usr/bin/env bash
# Demo mode sets its own plan, so screenshots cannot tell whether a real first launch starts the
# weekly balance. Run after a launch without -demo. Usage: tools/check_balance_start.sh <sim-udid>
set -euo pipefail
for _ in $(seq 20); do
  plan=$(xcrun simctl spawn "$1" defaults export app.assiette.ios - \
    | python3 -c 'import plistlib,sys; print(plistlib.loads(sys.stdin.buffer.read()).get("plan.data", b"").decode())')
  case "$plan" in *carrySince*) echo "balance started: $plan"; exit 0 ;; esac
  sleep 3
done
echo "the weekly balance has no start after a real launch: '$plan'" >&2
exit 1
