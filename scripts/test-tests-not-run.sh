#!/usr/bin/env bash
# Tests for tests-not-run.py. Runs in "Test the choice" and by hand.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
printf 'UITests/A/testOne\nUITests/A/testTwo\nUITests/B/testThree\nUITests/B/testFour\n' > "$tmp/planned.txt"
cat > "$tmp/cut.log" <<'L'
Test Case '-[UITests.A testOne]' started.
Test Case '-[UITests.A testOne]' passed (3.1 seconds).
Test Case '-[UITests.A testTwo]' started.
Test Case '-[UITests.A testTwo]' failed (5.0 seconds).
Test Case '-[UITests.B testThree]' started.
L
cat > "$tmp/all.log" <<'L'
Test Case '-[UITests.A testOne]' passed (3.1 seconds).
Test Case '-[UITests.A testTwo]' failed (5.0 seconds).
Test Case '-[UITests.B testThree]' passed (1.0 seconds).
Test Case '-[UITests.B testFour]' passed (1.0 seconds).
L
check() { # description, expected line (grep -F), file
    if "$here/tests-not-run.py" "$tmp/planned.txt" "$3" | grep -qF -- "$2"; then echo "ok   $1"
    else echo "FAIL $1: no line '$2' in: $("$here/tests-not-run.py" "$tmp/planned.txt" "$3" | tr '\n' '|')"; fails=$((fails + 1)); fi
}
check "cut at the limit: how many"           "2 of 4 planned UI tests did not run" "$tmp/cut.log"
check "the started test is named first"      "- B/testThree (started, no result: the limit struck here)" "$tmp/cut.log"
check "the never started test is named"      "- B/testFour" "$tmp/cut.log"
check "an annotation for the report"         "::warning title=Not run::2 of 4 tests did not run: B/testThree, B/testFour" "$tmp/cut.log"
check "a red test ran: not in the list"      "did not run" "$tmp/cut.log"
check "all ran: says so"                     "All 4 planned UI tests ran." "$tmp/all.log"
check "no log at all: all four not run"      "4 of 4 planned UI tests did not run" "$tmp/missing.log"
if "$here/tests-not-run.py" "$tmp/planned.txt" "$tmp/cut.log" | grep -q "testTwo"; then echo "FAIL a red test counts as run"; fails=$((fails + 1)); else echo "ok   a red test counts as run"; fi
if "$here/tests-not-run.py" "$tmp/planned.txt" "$tmp/all.log" | grep -q "::warning"; then echo "FAIL no annotation when all ran"; fails=$((fails + 1)); else echo "ok   no annotation when all ran"; fi
cat > "$tmp/over.log" <<'L'
Test Case '-[UITests.A testOne]' passed (3.1 seconds).
Test Case '-[UITests.A testTwo]' started.
Test Case '-[UITests.A testTwo]' exceeded execution time allowance of 8 Minutes. The test may have hung.
Test Case '-[UITests.B testThree]' passed (1.0 seconds).
Test Case '-[UITests.B testFour]' passed (1.0 seconds).
L
check "a test over its own time limit ran (red), it is no step limit" "All 4 planned UI tests ran." "$tmp/over.log"
# A test that skips itself (XCTSkip: an iPad's case on an iPhone, a server's case without it) ran
# to its end; the last one of a shard is not where a limit struck (2026-12-29, PR 674, shard 4).
cat > "$tmp/skip.log" <<'L'
Test Case '-[UITests.A testOne]' started.
Test Case '-[UITests.A testOne]' passed (3.1 seconds).
Test Case '-[UITests.A testTwo]' started.
Test Case '-[UITests.A testTwo]' skipped (0.1 seconds).
Test Case '-[UITests.B testThree]' started.
Test Case '-[UITests.B testThree]' passed (1.0 seconds).
Test Case '-[UITests.B testFour]' started.
Test Case '-[UITests.B testFour]' skipped (0.1 seconds).
L
check "skipped tests ran: all ran"           "All 4 planned UI tests ran." "$tmp/skip.log"
check "and how many skipped themselves"      "2 of them skipped themselves" "$tmp/skip.log"
if "$here/tests-not-run.py" "$tmp/planned.txt" "$tmp/skip.log" | grep -q "limit struck"; then echo "FAIL a skipped last test is where the limit struck"; fails=$((fails + 1)); else echo "ok   a skipped last test is no limit"; fi
if (( fails )); then echo "$fails failed"; exit 1; fi
echo "all passed"
