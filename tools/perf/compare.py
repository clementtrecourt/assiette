"""Table of the medians of before-*.json and after-*.json (see bench.sh)."""
import json
import re
import statistics
import sys
from collections import defaultdict
from pathlib import Path


def load(folder, side):
    """step -> {measure: values}, the repeats of one gesture ("… #3") taken together."""
    steps = defaultdict(lambda: defaultdict(list))
    for path in sorted(Path(folder).glob(f"{side}-*.json")):
        for name, step in json.loads(path.read_text()).items():
            for measure, value in step.items():
                steps[re.sub(r" #\d+$", "", name)][measure].append(value)
    return steps


before, after = load(sys.argv[1], "before"), load(sys.argv[1], "after")
print("| Gesture | n | longest block, ms | main thread busy, ms | frozen, ms |")
print("|---|---|---|---|---|")
missing = sorted(set(before) ^ set(after))
if missing:
    sys.exit(f"steps on one side only, the two builds did not do the same: {missing}")
for name in sorted(before):
    cells = []
    for measure in ("ms", "busy", "frozen"):
        a, b = (statistics.median(side[name][measure]) for side in (before, after))
        ratio = f" ({a / b:.1f}x)" if b >= 0.05 else ""
        cells.append(f"{a:.1f} → {b:.1f}{ratio}")
    print(f"| {name} | {len(before[name]['ms'])}/{len(after[name]['ms'])} | " + " | ".join(cells) + " |")
