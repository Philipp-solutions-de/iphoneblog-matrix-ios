#!/usr/bin/env python3
"""Did the tests run? Reads an xcodebuild test log (build.sh's build/<name>.log).

    scripts/tests-ran.py LOG [FILTER...]

FILTER is what build.sh gave `-only-testing:`: Target/Class or Target/Class/test (a trailing
"()" is allowed). Prints how many tests ran and how they ended, also into the job summary
(GITHUB_STEP_SUMMARY) in CI, and fails:

- when no test ran at all, unless ALLOW_NO_TESTS=1 says the run is empty on purpose;
- when a filter matched no test that ran: it names each one.

Why (#638): on 2026-12-28 four runs executed no test and looked green or nearly so: a list
without the "UITests/" prefix, a test file missing from the project, two runs that ended
"passed 0 failed 0". For a gate before an upload nothing is worse than a green run that tested
nothing.
"""
import os
import re
import sys

# XCTest, one line per result: "Test Case '-[UITests.Class testName]' passed (9.1 seconds)."
# In parallel runs: "Test case 'AppTests.Class/testName()' passed on 'Clone 1 of …' (0.1 seconds)"
SERIAL = re.compile(r"Test Case '-\[(?:\w+\.)?(\w+) (\w+)\]' (passed|failed|skipped)")
PARALLEL = re.compile(r"Test case '(?:\w+\.)?(\w+)/(\w+)\(\)' (passed|failed|skipped)")
# A test that crashes the app has a start and no result: xcodebuild writes "Restarting after
# unexpected exit, crash, or test timeout" and goes on with the next test. It counts as crashed.
SERIAL_START = re.compile(r"Test Case '-\[(?:\w+\.)?(\w+) (\w+)\]' started")
PARALLEL_START = re.compile(r"Test case '(?:\w+\.)?(\w+)/(\w+)\(\)' started")
RESTART = "Restarting after unexpected exit"
# A test over its time limit (build.sh, TEST_TIME_LIMIT): Xcode stops it and writes this instead
# of a result. It counts with the crashed, red, but is named for what it is.
OVER = re.compile(r"Test Case '-\[(?:\w+\.)?(\w+) (\w+)\]' exceeded execution time allowance")


def main(args):
    if not args:
        sys.exit(__doc__)
    log, filters = args[0], args[1:]
    try:
        text = open(log, errors="replace").read()
    except OSError as error:
        text = ""
        print(f"tests-ran: cannot read {log}: {error}", file=sys.stderr)
    ran = {}  # (class, test) -> last result
    counts = {"passed": 0, "failed": 0, "crashed": 0, "skipped": 0}
    crashed = []
    pending = None          # serial: the test that started and has no result yet
    started_parallel = set()

    def crash(test):
        ran[test] = "crashed"
        counts["crashed"] += 1
        crashed.append(test)

    over = set()
    for line in text.splitlines():
        m = OVER.search(line)
        if m:
            over.add((m[1], m[2]))
            continue
        m = SERIAL.search(line) or PARALLEL.search(line)
        if m:
            ran[(m[1], m[2])] = m[3]
            counts[m[3]] += 1
            if pending == (m[1], m[2]):
                pending = None
            started_parallel.discard((m[1], m[2]))
            continue
        m = SERIAL_START.search(line)
        if m:
            if pending:
                crash(pending)
            pending = (m[1], m[2])
            continue
        m = PARALLEL_START.search(line)
        if m:
            started_parallel.add((m[1], m[2]))
            continue
        if RESTART in line and pending:
            crash(pending)
            pending = None
    if pending:
        crash(pending)
    for test in sorted(started_parallel):
        crash(test)
    name = os.path.splitext(os.path.basename(log))[0]
    line = (f"Tests run ({name}): {len(ran)} tests, {counts['passed']} passed, "
            f"{counts['failed']} failed, " + (f"{counts['crashed']} crashed, " if counts["crashed"] else "")
            + f"{counts['skipped']} skipped")
    problems = []
    if not ran and os.environ.get("ALLOW_NO_TESTS") != "1":
        problems.append("no test ran" + (f" (filters: {' '.join(filters)})" if filters else ""))
    unmatched = []
    for f in filters:
        parts = f.removesuffix("()").split("/")
        cls, test = (parts[1] if len(parts) > 1 else ""), (parts[2] if len(parts) > 2 else "")
        if not any(c == cls and (not test or t == test) for c, t in ran):
            unmatched.append(f)
    if unmatched:
        problems.append(f"{len(unmatched)} of {len(filters)} filters matched no test: " + ", ".join(unmatched))
    def why(test):
        return "over its time limit (hung?)" if test in over else "crashed (started, no result)"

    print(f"build.sh: {line}")
    for c, t in crashed:
        print(f"build.sh: {why((c, t))}: {c}/{t}")
        if (c, t) in over and os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::error title=Over the time limit::{c}/{t} ran past its time limit and was stopped; the others ran on")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as out:
            out.write(line + "\n")
            for c, t in crashed:
                out.write(f"- {why((c, t))}: {c}/{t}\n")
            for p in problems:
                out.write(f"**{p}**\n")
    for p in problems:
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::error title=Tests did not run::{name}: {p}")
        print(f"build.sh: {name}: {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
