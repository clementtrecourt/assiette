#!/usr/bin/env bash
# Plays PerfBench on two PERF builds, in turn on the same simulator, and compares the medians.
# Usage: tools/perf/bench.sh <simulator udid> <before.app> <after.app> <output folder>
set -euo pipefail
sim=$1 before=$2 after=$3 out=$4
id=app.assiette.ios
mkdir -p "$out"

# Starts the app and waits for it to quit by itself.
play() {
  local app=$1 mode=$2 result=${3:-}
  # Same bundle id: installing over keeps the seeded store.
  xcrun simctl install "$sim" "$app"
  local data; data=$(xcrun simctl get_app_container "$sim" "$id" data)
  rm -f "$data/Documents/bench.json"
  xcrun simctl launch --console-pty "$sim" "$id" -bench "$mode" -AppleLanguages "(fr)" -AppleLocale fr_FR > "$out/console.log" 2>&1 &
  local pid=$!
  for _ in $(seq 180); do kill -0 $pid 2>/dev/null || break; sleep 1; done
  if kill -0 $pid 2>/dev/null; then echo "$mode did not finish"; xcrun simctl terminate "$sim" "$id" || true; return 1; fi
  wait $pid || true
  if [ -n "$result" ]; then cp "$data/Documents/bench.json" "$out/$result.json"; fi
}

play "$before" seed seed
cat "$out/seed.json"
# The first launch after an install pays for the system's own caches.
play "$before" launch; play "$after" launch
for round in 1 2 3; do
  play "$before" run "before-$round"
  play "$after" run "after-$round"
done
python3 -I "$(dirname "$0")/compare.py" "$out" | tee "$out/table.md"
