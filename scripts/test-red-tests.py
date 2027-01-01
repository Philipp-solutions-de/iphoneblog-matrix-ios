#!/usr/bin/env python3
"""Tests for testlog.py, first-try.py and ci-red-tests.py with made-up logs; no network. Runs in
the job "Pick a runner" beside the other script tests, and by hand: scripts/test-red-tests.py"""
import importlib.util
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import testlog  # noqa: E402


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(here, name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


first, red = load("first-try"), load("ci-red-tests")
fails = 0


def check(what, got, want):
    global fails
    if got == want:
        print(f"ok    {what}")
    else:
        fails += 1
        print(f"FAIL  {what}\n      wanted: {want!r}\n      got:    {got!r}")


STAMP = "2027-01-01T02:19:37.9343670Z "
result = lambda test, how, target="UITests": f"{STAMP}Test Case '-[{target}.{test.replace('/', ' ')}]' {how} (36.046 seconds)."
error = lambda test, text, at="/Users/ci/some folder/Tests/UITests/A.swift:12": f"{STAMP}{at}: error: -[UITests.{test.replace('/', ' ')}] : {text}"

log = "\n".join([
    f"{STAMP}UITests/A/testPlannedOnly",
    result("A/testGreen", "passed"),
    error("A/testRetry", "XCTAssertTrue failed - gone"), result("A/testRetry", "failed"), result("A/testRetry", "passed"),
    error("A/testRed", "XCTAssertTrue failed - first line"), error("A/testRed", "XCTAssertTrue failed - second line"),
    result("A/testRed", "failed"), result("A/testRed", "failed"),
    f"{STAMP}red-alone: UITests.A/testRed, alone (04:12:15)", result("A/testRed", "failed"),
    error("A/testNoFile", "Failed to not hittable: Button", at="<unknown>:0"), result("A/testNoFile", "failed"),
    result("A/testSkips", "skipped"),
    f"{STAMP}build.sh: over its time limit (hung?): A/testLong",
    f"{STAMP}##[error]A/testLong ran past its time limit and was stopped; the others ran on",
    result("A/testCrash", "passed"), f"{STAMP}##[error]UITests.A/testCrash: aborted, no result (green alone); log build/alone-1.log",
    result("B/testUnit", "failed", "AppTests"),
])
tests = testlog.read(log)
check("each test's verdict", {n: t.how for n, t in tests.items()}, {
    "UITests.A/testGreen": "first", "UITests.A/testRetry": "second", "UITests.A/testRed": "red", "UITests.A/testNoFile": "red",
    "UITests.A/testLong": "red", "UITests.A/testCrash": "second", "AppTests.B/testUnit": "red"})
check("the first failed line, without the folder", tests["UITests.A/testRed"].line, "A.swift:12: XCTAssertTrue failed - first line")
check("a failure without a file", tests["UITests.A/testNoFile"].line, "Failed to not hittable: Button")

# first-try.py
run = lambda branch="main", event="push", title="Build": {"head_branch": branch, "event": event, "display_title": title}
check("a push to main", first.group_of(run(), {"labels": ["self-hosted", "mbp"]}), "main")
check("a release tag", first.group_of(run("v1.2.2-rc1"), {"labels": ["self-hosted"]}), "main")
check("named tests", first.group_of(run("ai/x", "workflow_dispatch", "Named UI tests"), {"labels": ["self-hosted"]}), "named")
check("named tests on GitHub's Mac", first.group_of(run("ai/x", "workflow_dispatch", "Named UI tests on GitHub's Mac"), {"labels": ["xcode-27"]}), "hosted")
check("the weekly run", first.group_of(run(event="schedule"), {"labels": ["xcode-27"]}), "hosted")
check("a full run on a branch counts nowhere", first.group_of(run("ai/x", "workflow_dispatch"), {"labels": ["self-hosted"]}), None)
results = [(f"2026-12-{d:02}T00:00:00Z", "main", {"A/testGood": "first", "A/testOnce": "second" if d == 5 else "first",
                                                 "A/testBad": "red" if d % 2 else "first"}) for d in range(1, 21)]
results.append(("2026-12-30T00:00:00Z", "named", {"A/testGood": "red"}))
report = first.table(first.add_up(results), 95)
rows = [l for l in report.splitlines() if l.startswith("| `")]
check("10 of 20 is surely below 95 %", rows, ["| `A/testBad` | 20 | 10 (50.0 %) | 0 | 10 | 2026-12-19 | yes | none | none |"])
check("19 of 20 is 95 %, a red named run moves nothing", "3 tests, 1 below 95 %." in report, True)
check("20 green runs do not show 95 %", "59 green runs without a red one: 0 tests" in report, True)
rows = [l for l in first.table(first.add_up(results[:5]), 95).splitlines() if "testOnce" in l]
check("one red in five runs: too few", "| 5 | 4 (80.0 %) | 1 | 0 | 2026-12-05 | no |" in rows[0], True)

# ci-red-tests.py
url = "https://github.com/o/r/actions/runs/7"
steps = red.plan(tests, {}, url)
check("an issue for each red or killed test, none for a retry", [(a, t) for a, t, _ in steps],
      [("create", f"Red at night: {t}") for t in ("AppTests.B/testUnit", "UITests.A/testCrash", "UITests.A/testLong", "UITests.A/testNoFile", "UITests.A/testRed")])
text = steps[-1][2]
check("it says the run, the line and who looks", all(s in text for s in (url, "A.swift:12: XCTAssertTrue failed - first line", "Our agents look at this first")), True)
issue = lambda n, state, *texts: {"number": n, "state": state, "texts": list(texts)}
known = {"Red at night: UITests.A/testRed": issue(1, "OPEN"), "Red at night: UITests.A/testLong": issue(2, "CLOSED"),
         "Red at night: UITests.A/testRetry": issue(3, "OPEN"), "Red at night: UITests.A/testNoFile": issue(4, "OPEN", f"x {url}")}
check("a line in the open one, the closed one opens again, this run only once",
      [(a, t) for a, t, _ in red.plan(tests, known, url) if a != "create"], [("reopen", 2), ("comment", 1), ("comment", 3)])
known["Red at night: UITests.A/testRetry"]["state"] = "CLOSED"
check("green on a later try opens nothing again", 3 in [t for _, t, _ in red.plan(tests, known, url)], False)
many = testlog.read("\n".join(result(f"A/testN{n}", "failed") for n in range(11)))
steps = red.plan(many, {}, url)
check("eleven at once: one issue", [(a, t) for a, t, _ in steps], [("create", red.TOGETHER)])
both = red.merge([result("A/testX", "passed"), result("A/testX", "failed")])
check("red in one of two jobs is red", both["UITests.A/testX"].how, "red")

secret = ("A.swift:1: no room !abc:chat.example.org for @some.one:chat.example.org at http://10.0.0.1:8008/x, mail a.b@example.org, "
          "host mac-5.local, file /Users/ci/x/y.txt `code`; texts: [\"Somebody's words\"]")
check("nothing private in the line", red.public(secret),
      "A.swift:1: no room <id> for <id> at <address> mail <mail>, host <address>, file <file> 'code'")
check("numbers and times stay", red.public('("250.0") is greater than ("0.5"), 04:12:15, {{62.0, 425.0}, {326.0, 36.0}}'),
      '("250.0") is greater than ("0.5"), 04:12:15, {{62.0, 425.0}, {326.0, 36.0}}')
check("a long line is cut", len(red.public("x" * 900)), 300)

print("all passed" if not fails else f"{fails} failed")
sys.exit(1 if fails else 0)
