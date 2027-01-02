#!/usr/bin/env python3
"""Name the UI tests a shard planned but never finished (#666): a step that ran into its time
limit leaves no result for the rest, and "red" alone hides how much went untested.

    scripts/tests-not-run.py PLANNED LOG

PLANNED is the shard's list (build/ui-shard.txt, lines UITests/<Class>/<test>), LOG the
xcodebuild log (build/ui.log, lines "Test Case '-[UITests.<Class> <test>]' passed|failed").
Prints a few lines for the job summary; with any test not run, also one annotation
"::warning title=Not run::<n> of <m> tests did not run: …", which the weekly report reads. The
test that had started but not ended is named first: there the limit struck.
Exit 0 always: the step only reports; the red step before it keeps the job red.
"""
import re
import sys


def main(planned_path, log_path):
    planned = [l.strip() for l in open(planned_path) if l.strip() and not l.startswith("#")]
    try:
        log = open(log_path, errors="replace").read()
    except OSError:
        log = ""
    ended = {f"UITests/{c}/{t}" for c, t in re.findall(r"Test Case '-\[UITests\.(\w+) (\w+)\]' (?:passed|failed)", log)}
    started = [f"UITests/{c}/{t}" for c, t in re.findall(r"Test Case '-\[UITests\.(\w+) (\w+)\]' started", log)]
    # A test over its own time limit ended too (build.sh, TEST_TIME_LIMIT): red, not "not run".
    ended |= {f"UITests/{c}/{t}" for c, t in re.findall(r"Test Case '-\[UITests\.(\w+) (\w+)\]' exceeded execution time allowance", log)}
    # A test that skips itself (XCTSkip) ran to its end, too: not "not run", and not where a limit struck.
    skipped = {f"UITests/{c}/{t}" for c, t in re.findall(r"Test Case '-\[UITests\.(\w+) (\w+)\]' skipped", log)}
    ended |= skipped
    hung = [t for t in started if t not in ended]
    missing = [t for t in planned if t not in ended]
    if not missing:
        print(f"All {len(planned)} planned UI tests ran.")
        if skipped:
            print(f"{len(skipped & set(planned))} of them skipped themselves.")
        return
    first = hung[-1] if hung and hung[-1] in missing else None
    rest = [t for t in missing if t != first]
    short = [t.removeprefix("UITests/") for t in ([first] if first else []) + rest]
    print(f"{len(missing)} of {len(planned)} planned UI tests did not run to the end:")
    if first:
        print(f"- {short[0]} (started, no result: the limit struck here)")
    for t in short[1 if first else 0:]:
        print(f"- {t}")
    names = ", ".join(short[:40]) + (f" and {len(short) - 40} more" if len(short) > 40 else "")
    print(f"::warning title=Not run::{len(missing)} of {len(planned)} tests did not run: {names}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: tests-not-run.py PLANNED LOG")
    main(sys.argv[1], sys.argv[2])
