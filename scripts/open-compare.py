#!/usr/bin/env python3
"""Throwaway: where does the time go when the long thread opens, old app against new?

    open-compare.py <folder>      reads <round>-old.log and <round>-new.log, the lines "PERF-STEP …"

A round's number is the median of its repeats. "clear" when the medians over the rounds differ by 10 %
or more and fewer than 5 % of all ways to deal the rounds to the two versions put the means as far apart; with
fewer than four rounds each there is no verdict. The rule stands here before the measurement.
"""
import itertools, pathlib, re, statistics as st, sys
NAMES = {
    "clock.total": "testOpenThread's own number", "clock.tap": "- the tap on the thread's row",
    "clock.send": "- look for the message field", "clock.back": "- look for the back button",
    "clock.backtap": "- the tap back", "clock.return": "- look for the row in the room",
    "look_room.s": "one look at the app, in the room", "look_thread.s": "one look at the app, in the thread",
    "quiet.held": "nobody looks: main thread held, in 6 s", "quiet.settled": "nobody looks: last hold ends after the tap",
}
def read(log):
    got = {}
    for kind, n, rest in re.findall(r"PERF-STEP (\w+) (\d+) (.*)", log.read_text(errors="replace")):
        for k, v in re.findall(r"(\w+)=(-?[\d.]+)", rest):
            got.setdefault(f"{kind}.{k}", {})[int(n)] = float(v)   # a retry's numbers replace the first try's
    return {k: st.median(v.values()) for k, v in got.items()}
def chance(a, b):
    both, seen, hits, total = a + b, abs(st.mean(b) - st.mean(a)), 0, 0
    for pick in itertools.combinations(range(len(both)), len(a)):
        x = [both[i] for i in pick]; y = [both[i] for i in range(len(both)) if i not in pick]
        hits += abs(st.mean(y) - st.mean(x)) >= seen - 1e-9; total += 1
    return hits / total
rounds = {"old": [], "new": []}
for log in sorted(pathlib.Path(sys.argv[1]).glob("*.log")):
    side = log.stem.split("-")[-1]
    if side in rounds: rounds[side].append(read(log))
print("| what, in seconds | old | new | new to old | chance | old, each round | new, each round |\n|---|---:|---:|---:|---:|---|---|")
for key, name in NAMES.items():
    a, b = ([r[key] for r in rounds[s] if key in r] for s in ("old", "new"))
    if not a or not b: print(f"| {name} | – | – | | | {a} | {b} |"); continue
    ma, mb = st.median(a), st.median(b); p = chance(a, b)
    word = "" if min(len(a), len(b)) < 4 else " **clear**" if ma and abs(mb / ma - 1) >= .1 and p < .05 else " not clear"
    f = lambda v: ", ".join(f"{x:.2f}" for x in v)
    print(f"| {name} | {ma:.2f} | {mb:.2f} | {f'{mb / ma - 1:+.0%}' if ma else '–'}{word} | {p:.0%} | {f(a)} | {f(b)} |")
