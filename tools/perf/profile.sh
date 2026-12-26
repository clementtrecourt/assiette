#!/usr/bin/env bash
# Where the time goes: samples a PERF build while it repeats one gesture (see PerfBench).
# Usage: tools/perf/profile.sh <simulator udid> <app> <output folder>
set -euo pipefail
sim=$1 app=$2 out=$3
id=app.assiette.ios
mkdir -p "$out"
xcrun simctl install "$sim" "$app"
xcrun simctl launch --console-pty "$sim" "$id" -bench seed -AppleLanguages "(fr)" -AppleLocale fr_FR || true
cat "$(xcrun simctl get_app_container "$sim" "$id" data)/Documents/bench.json"
# One after the other: together they would slow each other down.
for gesture in digit journal search letters tabs; do
  pid=$(xcrun simctl launch --terminate-running-process "$sim" "$id" -bench "loop-$gesture" -AppleLanguages "(fr)" -AppleLocale fr_FR | awk '{print $NF}')
  sleep 7
  # `sample` now and then comes back with nothing.
  for _ in 1 2 3; do
    sample "$pid" 5 1 -mayDie -file "$out/$gesture.txt" > /dev/null || true
    if grep -q "Thread_" "$out/$gesture.txt"; then break; fi
    echo "empty profile for $gesture"
  done
done
