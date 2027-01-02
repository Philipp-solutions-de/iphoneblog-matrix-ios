#!/usr/bin/env python3
"""NEVER MERGE. Reads the six logs of measure-507.sh and says whether 507 can be merged.

1. testOpenThreadsList passes in all three "after" rounds, first try, with five times each.
2. testOpenThread passes in all six rounds, and its time after is at most LIMIT times the time
   before (median of the rounds' bests; the first of five is the warm-up, as in perf-gate.py).
   When the "before" rounds alone differ by more than LIMIT, the Mac was too busy for that limit:
   then GATE, the limit of the normal performance run, counts.
The exit code: 0 merge, 1 do not merge."""
import glob
import os
import re
import statistics
import sys

LIMIT, GATE, ROUNDS, TIMES = 1.25, 2.0, 3, 5
NUMBERS = re.compile(r"PerformanceTests (\w+)\]' measured \[Clock Monotonic Time, s\].*?values: \[([^\]]*)\]")
PASSED = re.compile(r"Test Case '-\[PerfTests\.PerformanceTests (\w+)\]' passed")
found = {}
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.log"))):
    kind = os.path.basename(path)[:-4].split("-")[1]
    with open(path, errors="replace") as f:
        text = f.read()
    passed = set(PASSED.findall(text))
    numbers = {t: [float(v) for v in vs.split(",") if v.strip()] for t, vs in NUMBERS.findall(text)}
    for test in ["testOpenThread"] + (["testOpenThreadsList"] if kind == "after" else []):
        ok = test in passed and len(numbers.get(test, [])) == TIMES
        found.setdefault((test, kind), []).append(numbers[test] if ok else None)
        print(f"507: {os.path.basename(path)[:-4]:9} {test:20} {'passed' if ok else 'RED   '} "
              + " ".join(f"{v:.2f}" for v in numbers.get(test, [])))


def bests(test, kind):
    return [min(v[1:]) for v in found.get((test, kind), []) if v]


red = [f"{t} {k}: {len(bests(t, k))} of {ROUNDS} rounds passed"
       for t, k in (("testOpenThreadsList", "after"), ("testOpenThread", "before"), ("testOpenThread", "after"))
       if len(bests(t, k)) != ROUNDS]
lists = bests("testOpenThreadsList", "after")
if lists:
    print(f"507: testOpenThreadsList, bests {min(lists):.2f} to {max(lists):.2f} s, spread {max(lists) / min(lists):.2f}")
before, after = bests("testOpenThread", "before"), bests("testOpenThread", "after")
if before and after:
    spread, ratio = max(before) / min(before), statistics.median(after) / statistics.median(before)
    limit = LIMIT if spread <= LIMIT else GATE
    print(f"507: testOpenThread, before {statistics.median(before):.2f} s, after {statistics.median(after):.2f} s, "
          f"ratio {ratio:.2f}, limit {limit}, spread of before alone {spread:.2f}")
    if ratio > limit:
        red.append(f"testOpenThread is {ratio:.2f} times as slow, limit {limit}")
print("507: VERDICT " + ("DO NOT MERGE: " + "; ".join(red) if red else "MERGE"))
sys.exit(1 if red else 0)
