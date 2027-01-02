#!/usr/bin/env python3
"""The performance gate (docs/performance.md).

    scripts/perf-gate.py build/perf.xcresult [--write-baseline]
    scripts/perf-gate.py --median build/perf.log build/perf-rerun-1.log build/perf-rerun-2.log

Reads the numbers the performance tests measured (from build/perf.log, the lines xcodebuild
prints as "measured [<metric>, <unit>] average: …, values: [...]"). Of each metric it drops the
first iteration (the warm-up) and takes the best of the rest: a shared runner only adds time.
It fails when:

- a metric is over its **budget** in scripts/perf-baseline.json ("budgets"; empty: the CI
  simulator's hitches are its own, not a phone's), or
- a gated metric is worse than its **baseline** by more than the relative tolerance (1.0: twice
  the baseline) *and* the absolute slack, both in the same file; "per_test" can give one test
  its own slack.

A smoke test (docs/performance.md): it catches a screen that got twice as slow, not a frame.
A test that did not run, a metric it did not report, a log without numbers and a file without
baselines fail too: a gate that silently measures less is no gate. So does a gated metric that was
measured and has no baseline (#591), unless its test is listed in "no_baseline_yet": then the
table shows its number, and only that. `--write-baseline` writes the bests as the new baselines,
takes their tests off that list and keeps budgets and tolerances. Writes a Markdown table to
build/perf-report.md for the CI summary.

**A regression is measured three times, and so is a test without a number** (docs/performance.md,
"The gate"). Those tests go to build/perf-again.txt and the gate ends with 3; scripts/perf.sh runs
them twice more and calls the gate with `--median` and the three logs. A metric is then judged by
the median of its per-run bests: one noisy run no longer fails the gate, a real regression still
does, and so does a test that gave no number in any of the three.

**On a pull request that verdict is a warning** (PERF_WARN_ONLY, set by perf.yml), on the run's page
and at the top of the summary, and the gate ends with 0. What says nothing about the Mac's speed
stays red everywhere (exit 1): a crash while a test that gave no number ran, an xcodebuild that did
not end, a log without numbers, a metric without a baseline.
Standard library only.
"""
import json
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASELINE = os.path.join(HERE, "scripts", "perf-baseline.json")
LOG = os.path.join(HERE, "build", "perf.log")
REPORT = os.path.join(HERE, "build", "perf-report.md")
AGAIN = os.path.join(HERE, "build", "perf-again.txt")
# As red-alone.sh's: the app or the test runner went down.
CRASH = re.compile(r"Restarting after unexpected exit|encountered an error|error: .*(crashed|is not running)")
ENDED = re.compile(r"\*\* TEST EXECUTE (SUCCEEDED|FAILED|INTERRUPTED) \*\*")

LINE = re.compile(r"Test Case '-\[PerfTests\.PerformanceTests (\w+)\]' measured \[(.+?), ([^\]]+)\] "
                  r"average: [^,]+, relative standard deviation: [^,]+, values: \[([^\]]*)\]")


def measured(log):
    out = {}
    with open(log, errors="replace") as f:
        for line in f:
            m = LINE.search(line)
            if not m:
                continue
            test, metric, unit, values = m.groups()
            vals = [float(v) for v in values.split(",") if v.strip()]
            if vals:
                # The first iteration warms up (caches, the first layout) and is dropped; of the
                # rest the best counts, because a shared runner only ever adds time, never takes it.
                rest = vals[1:] or vals
                out.setdefault(test, {})[metric] = {"best": min(rest), "unit": unit, "values": vals}
    return out


def median_of(logs):
    """Each metric's median of the per-run bests over the logs that measured it. The first log
    is the full run; the others are the re-runs of the tests that regressed in it or gave no number."""
    runs = [measured(log) for log in logs]
    out = {}
    for run in runs:
        for test, metrics in run.items():
            for metric, m in metrics.items():
                bests = [r[test][metric]["best"] for r in runs if metric in r.get(test, {})]
                out.setdefault(test, {})[metric] = dict(m, best=statistics.median(bests), runs=bests)
    return out


def broken(logs, expected):
    """What went wrong beside the numbers, per log: no end of xcodebuild, or a crash with a test that
    gave no number. The first log is to hold every expected test; a re-run only those asked again."""
    out = []
    asked = None
    for log in logs:
        with open(log, errors="replace") as f:
            text = f.read()
        got, name = measured(log), os.path.basename(log)
        silent = sorted(t for t in (expected if asked is None else asked) if t not in got)
        if not ENDED.search(text):
            out.append(f"{name}: xcodebuild did not end")
        elif silent and CRASH.search(text):
            out.append(f"{name}: the app or the test runner crashed, and no number from {', '.join(silent)}")
        if asked is None and os.path.exists(AGAIN):
            with open(AGAIN) as f:
                asked = f.read().split()
    return out


def main():
    write = "--write-baseline" in sys.argv
    again = "--median" in sys.argv   # the second and last verdict
    logs = sys.argv[sys.argv.index("--median") + 1:] if again else [LOG]
    for log in logs:
        if not os.path.exists(log):
            sys.exit(f"perf-gate: no {log}; run scripts/perf.sh first")
    got = median_of(logs)
    with open(BASELINE) as f:
        conf = json.load(f)

    if write:
        for test, metrics in got.items():
            for metric in conf["gated"]:
                if metric in metrics:
                    conf["baselines"].setdefault(test, {})[metric] = round(metrics[metric]["best"], 4)
                    if test in conf.get("no_baseline_yet", []):
                        conf["no_baseline_yet"].remove(test)
        with open(BASELINE, "w") as f:
            json.dump(conf, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print(f"perf-gate: baselines written for {len(got)} tests")

    waiting = conf.get("no_baseline_yet", [])
    # `hard`: red everywhere and at once. `failures`: another measurement may say otherwise.
    failures, hard = [], broken(logs, [*conf["baselines"], *waiting])
    if not got:
        hard.append("no measured numbers in the log")
    if not conf["baselines"]:
        hard.append("no baselines: run scripts/perf.sh baseline and commit scripts/perf-baseline.json")
    rows = ["| test | metric | best | baseline | budget | |", "|---|---|---:|---:|---:|---|"]
    repeat = set()   # the tests to measure again
    for test, base in sorted(conf["baselines"].items()):
        if test not in got:
            repeat.add(test)
            failures.append(f"{test}: did not run or reported nothing")
            rows.append(f"| {test} | – | – | – | – | did not run |")
            continue
        for metric, baseline in sorted(base.items()):
            m = got[test].get(metric)
            budget = conf["budgets"].get(test, {}).get(metric, conf["budgets"].get("*", {}).get(metric))
            if m is None:
                repeat.add(test)
                failures.append(f"{test}: no {metric}")
                rows.append(f"| {test} | {metric} | – | {baseline} | {budget or ''} | missing |")
                continue
            value = m["best"]
            tol = conf["tolerance"]
            slack = tol.get("per_test", {}).get(test, {}).get(metric, tol["absolute"].get(metric, 0))
            verdict = "ok"
            if budget is not None and value > budget:
                verdict = "over budget"
                repeat.add(test)
                failures.append(f"{test}: {metric} {value:.3f} {m['unit']} over the budget {budget}")
            elif value > baseline * (1 + tol["relative"]) and value - baseline > slack:
                verdict = "regressed"
                repeat.add(test)
                failures.append(f"{test}: {metric} {value:.3f} {m['unit']} against baseline {baseline} "
                                f"(+{(value / baseline - 1) * 100 if baseline else 0:.0f} %, slack {slack})")
            if len(m["runs"]) > 1:
                verdict += " (median of " + ", ".join(f"{b:.3f}" for b in m["runs"]) + ")"
            rows.append(f"| {test} | {metric} | {value:.3f} {m['unit']} | {baseline} | "
                        f"{budget if budget is not None else ''} | {verdict} |")

    for test in waiting:
        if test not in got:
            repeat.add(test)
            failures.append(f"{test}: did not run or reported nothing")
            rows.append(f"| {test} | – | – | – | – | did not run |")
    for test, metrics in sorted(got.items()):
        for metric in conf["gated"]:
            if metric not in metrics or metric in conf["baselines"].get(test, {}):
                continue
            if test not in waiting:
                hard.append(f"{test}: {metric} has no baseline in scripts/perf-baseline.json")
            m = metrics[metric]
            rows.append(f"| {test} | {metric} | {m['best']:.3f} {m['unit']} | – |  | "
                        f"{'no baseline yet, not judged' if test in waiting else 'no baseline'} |")

    os.makedirs(os.path.dirname(REPORT), exist_ok=True)
    if not again:
        with open(AGAIN, "w") as f:
            f.write("".join(t + "\n" for t in sorted(repeat)))
    warn = bool(again and failures and not hard and os.environ.get("PERF_WARN_ONLY"))
    found = "\n".join(f"- {x}" for x in hard + failures) + "\n"
    with open(REPORT, "w") as f:
        f.write("## Performance\n\n")
        if warn:
            f.write("> [!WARNING]\n> Over the line in three measurements. On a pull request this is a warning and "
                    "holds nothing up; on `main` the same is red. GitHub's Macs differ by up to twice in "
                    "speed, so compare with `main`'s next run.\n\n" + found + "\n")
        f.write("\n".join(rows) + "\n")
        if (hard or failures) and not warn:
            f.write("\n**Failed:**\n\n" + found)
    print("\n".join(rows))
    if warn:
        print("\nperf-gate: WARNING\n" + found)
        print("::warning title=Performance, over the line::" + "; ".join(failures))
        return
    if hard or failures:
        print("\nperf-gate: FAILED\n" + found)
        sys.exit(1 if hard else 3)
    print("\nperf-gate: passed")


if __name__ == "__main__":
    main()
