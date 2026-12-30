#!/usr/bin/env bash
# Tests for perf-gate.py on made-up logs, in a copy, so no result of this checkout is touched.
# Runs in perf.yml before the measurement, and by hand: scripts/test-perf-gate.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/scripts" "$tmp/build"
cp "$here/perf-gate.py" "$tmp/scripts/"
cat > "$tmp/scripts/perf-baseline.json" <<'JSON'
{"gated": ["Clock Monotonic Time", "First messages"], "no_baseline_yet": ["testWaits"], "budgets": {},
 "tolerance": {"relative": 1.0, "absolute": {"Clock Monotonic Time": 2.0}},
 "baselines": {"testLaunch": {"Clock Monotonic Time": 10}}}
JSON
m() { echo "x.swift:1: Test Case '-[PerfTests.PerformanceTests $1]' measured [$2, s] average: 9.0, relative standard deviation: 1%, values: [99, $3, $3]"; }
fails=0
check() { # want (passed|FAILED), description, text wanted in the output; the log on stdin
    cat > "$tmp/build/perf.log"
    local out; out="$(python3 "$tmp/scripts/perf-gate.py" 2>&1 || true)"
    if grep -q "perf-gate: $1" <<<"$out" && grep -qF -- "$3" <<<"$out"; then echo "ok   $2"
    else echo "FAIL $2: want $1 with \"$3\""; sed 's/^/     /' <<<"$out"; fails=$((fails + 1)); fi
}
launch="$(m testLaunch "Clock Monotonic Time" 11)"; waits="$(m testWaits "First messages" 20)"
check passed "a test on the waiting list is shown, not judged" "| testWaits | First messages | 20.000 s | – |  | no baseline yet, not judged |" <<<"$launch
$waits"
check FAILED "a gated metric without a baseline"               "testNew: Clock Monotonic Time has no baseline" <<<"$launch
$waits
$(m testNew "Clock Monotonic Time" 5)"
check passed "a metric that is not gated needs none"           "| testLaunch | Clock Monotonic Time | 11.000 s | 10 |  | ok |" <<<"$launch
$waits
$(m testLaunch "First fresh" 5)"
check FAILED "a waiting test that did not run"                 "testWaits: did not run" <<<"$launch"
check FAILED "twice as slow"                                   "testLaunch: Clock Monotonic Time 30.000 s against baseline 10" <<<"$(m testLaunch "Clock Monotonic Time" 30)
$waits"
printf '%s\n%s\n' "$launch" "$waits" > "$tmp/build/perf.log"
python3 "$tmp/scripts/perf-gate.py" --write-baseline > /dev/null
if python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); assert c["no_baseline_yet"]==[] and c["baselines"]["testWaits"]=={"First messages":20.0}' "$tmp/scripts/perf-baseline.json" 2>/dev/null
then echo "ok   --write-baseline takes the test off the list"; else echo "FAIL --write-baseline"; fails=$((fails + 1)); fi
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
