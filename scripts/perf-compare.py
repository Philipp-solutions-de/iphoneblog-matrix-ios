#!/usr/bin/env python3
"""Two versions of the app, measured in turns on the same Mac (.github/workflows/perf-compare.yml,
docs/performance.md, "Two versions side by side").

    perf-compare.py <folder> <old name> <new name>

Reads <folder>/<round>-old.log and <round>-new.log, each the output of one `perf.sh run`. A round's
number is the median of its five measured values, the first one included. Prints a table for the
job summary with the verdict per metric:

  clearly slower / clearly faster   the medians over the rounds differ by 10 % or more, and fewer
                                    than 5 % of all ways to deal the rounds to the two versions
                                    give a difference as large (exact permutation test, both ways)
  no clear difference               otherwise
  not enough rounds                 a version has fewer than five

The rule stands here, before the measurement, so the numbers cannot choose it. A round whose test
failed twice gives no number and is named. Always exits 0: the reader decides.
"""
import itertools
import pathlib
import re
import statistics
import sys

METRICS = {("testOpenThread", "Clock Monotonic Time"): "s", ("testScrollThread", "Hitch time ratio"): "ms/s"}
LINE = re.compile(r"PerformanceTests (test\w+)\]' measured \[([^,\]]+), [^\]]*\].*?values: \[([^\]]*)\]")
LEAST, MARGIN, CHANCE = 5, 0.10, 0.05


def numbers(log):
    """{(test, metric): median} of one round; a retry's numbers replace the first try's."""
    found = {}
    for test, metric, values in LINE.findall(log.read_text(errors="replace")):
        if (test, metric) in METRICS:
            found[(test, metric)] = statistics.median(float(v) for v in values.split(","))
    return found


def chance(old, new):
    """How often chance alone gives a difference of the medians this large."""
    everything, seen = old + new, abs(statistics.median(new) - statistics.median(old))
    hits = total = 0
    for picked in itertools.combinations(range(len(everything)), len(old)):
        a = [everything[i] for i in picked]
        b = [everything[i] for i in range(len(everything)) if i not in picked]
        hits += abs(statistics.median(b) - statistics.median(a)) >= seen - 1e-9
        total += 1
    return hits / total


def verdict(old, new):
    if min(len(old), len(new)) < LEAST:
        return "not enough rounds"
    ratio = statistics.median(new) / statistics.median(old) - 1 if statistics.median(old) else 0
    p = chance(old, new)
    if abs(ratio) >= MARGIN and p < CHANCE:
        return f"**clearly {'slower' if ratio > 0 else 'faster'}** ({ratio:+.0%}, chance {p:.1%})"
    return f"no clear difference ({ratio:+.0%}, chance {p:.0%})"


def main(folder, old_name, new_name):
    rounds = {"old": {}, "new": {}}
    missing = []
    for log in sorted(pathlib.Path(folder).glob("*.log")):
        number, _, side = log.stem.partition("-")
        if side not in rounds or not number.isdigit():
            continue
        rounds[side][int(number)] = numbers(log)
        missing += [f"round {int(number)}, {side}: {test}" for test, metric in METRICS if (test, metric) not in rounds[side][int(number)]]
    print(f"### {old_name} (old) against {new_name} (new)\n")
    print("| test | version | median | from – to | each round |\n|---|---|---:|---|---|")
    ends = []
    for key, unit in METRICS.items():
        series = {side: [r[key] for _, r in sorted(rounds[side].items()) if key in r] for side in rounds}
        for side, values in series.items():
            if values:
                print(f"| {key[0]} | {side} | {statistics.median(values):.1f} {unit} | {min(values):.1f} – {max(values):.1f} | {', '.join(f'{v:.1f}' for v in values)} |")
            else:
                print(f"| {key[0]} | {side} | – | – | none |")
        ends.append(f"- `{key[0]}`: new is {verdict(series['old'], series['new'])}")
    print("\n" + "\n".join(ends).replace("new is no", "no").replace("new is not", "not"))
    if missing:
        print("\nNo number: " + "; ".join(missing) + ".")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("usage: perf-compare.py <folder> <old name> <new name>")
    main(*sys.argv[1:])
