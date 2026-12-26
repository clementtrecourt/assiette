"""Heaviest functions of the main thread in a `sample` report: hot.py <report> [pattern]

Inclusive milliseconds, a function counted once per stack. With a pattern, only matching functions."""
import re
import sys
from collections import Counter

LINE = re.compile(r"^([ +!:|]*)(\d+) (.*?)(?:  \(in ([^)]*)\))?(?: \+ [\d,.x a-f]+)?(?:  \[.*)?$")


def main_thread(path):
    inside = False
    for line in open(path, errors="replace"):
        if "Main Thread" in line or "com.apple.main-thread" in line:
            inside = True
        elif inside and re.match(r"^    \d+ Thread_", line):
            return
        if inside and (match := LINE.match(line.rstrip("\n"))):
            yield len(match[1]), int(match[2]), re.sub(r"\s+\+ [\d,.]+$", "", match[3]), match[4] or ""


def main():
    pattern = re.compile(sys.argv[2]) if len(sys.argv) > 2 else None
    inclusive, own, stack, total = Counter(), Counter(), [], 0
    for depth, count, name, image in main_thread(sys.argv[1]):
        while stack and stack[-1][0] >= depth:
            stack.pop()
        key = f"{name[:150]}  [{image}]"
        if not stack:
            total = max(total, count)
        else:
            own[stack[-1][1]] -= count
        own[key] += count
        if all(key != above for _, above in stack):
            inclusive[key] += count
        stack.append((depth, key))
    for title, table in (("INCLUSIVE", inclusive), ("SELF", own)):
        print(f"== {title}, of {total} samples")
        shown = [(k, v) for k, v in table.most_common() if not pattern or pattern.search(k)]
        for key, value in shown[:45]:
            print(f"{value:6} {100 * value / max(total, 1):5.1f}%  {key}")


main()
