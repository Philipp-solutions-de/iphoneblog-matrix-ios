#!/usr/bin/env bash
# Tests for perf-gate.py and perf.sh's gate_run on made-up logs, in a copy, so no result of this
# checkout is touched.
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
    { cat; echo "** TEST EXECUTE FAILED **"; } > "$tmp/build/perf.log"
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
printf '%s\n%s\n%s\n' "$launch" "$waits" "** TEST EXECUTE SUCCEEDED **" > "$tmp/build/perf.log"
python3 "$tmp/scripts/perf-gate.py" --write-baseline > /dev/null
if python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); assert c["no_baseline_yet"]==[] and c["baselines"]["testWaits"]=={"First messages":20.0}' "$tmp/scripts/perf-baseline.json" 2>/dev/null
then echo "ok   --write-baseline takes the test off the list"; else echo "FAIL --write-baseline"; fails=$((fails + 1)); fi

# The whole way, perf.sh's own gate_run with a measure that hands out made-up logs: the first run, then
# the two re-runs. want_code 0 green, 1 and 3 red.
cat > "$tmp/scripts/perf-baseline.json" <<'JSON'
{"gated": ["Clock Monotonic Time"], "no_baseline_yet": [], "budgets": {},
 "tolerance": {"relative": 1.0, "absolute": {"Clock Monotonic Time": 2.0}},
 "baselines": {"testLaunch": {"Clock Monotonic Time": 10}, "testOpen": {"Clock Monotonic Time": 10}}}
JSON
sed -n '/^gate_run() {/,/^}/p' "$here/perf.sh" > "$tmp/gate_run.sh"
E="** TEST EXECUTE FAILED **"   # how xcodebuild ends; a log without it did not end
open() { m testOpen "Clock Monotonic Time" "$1"; }
silent="x.swift:9: error: -[PerfTests.PerformanceTests testOpen] : Timed out while evaluating UI query."
crash="Restarting after unexpected exit, crash, or test timeout in PerformanceTests.testOpen()"
way() { # want_code, want_reruns, description, text wanted in the report or the output, first log, re-run 1, re-run 2
    rm -f "$tmp"/build/*; printf '%s\n' "$(m testLaunch "Clock Monotonic Time" 11)" "$5" > "$tmp/build/perf.log"
    printf '%s\n' "$6" > "$tmp/first"; printf '%s\n' "$7" > "$tmp/second"
    local code=0 out
    out="$(cd "$tmp" && set -e && result=build/perf.xcresult && . ./gate_run.sh && reruns=0
        measure() { reruns=$((reruns + 1)); echo "MEASURED ${*:3}"; if (( reruns == 1 )); then cp first "$1"; else cp second "$1"; fi; }
        gate_run 2>&1)" || code=$?
    local reruns; reruns="$(grep -c '^MEASURED -only-testing PerfTests/PerformanceTests/testOpen$' <<<"$out" || true)"
    if [[ "$code" == "$1" && "$reruns" == "$2" ]] && grep -qF -- "$4" <<<"$(cat "$tmp/build/perf-report.md")
$out"; then echo "ok   $3"
    else echo "FAIL $3: code $code (want $1), $reruns re-runs (want $2), \"$4\""; sed 's/^/     /' <<<"$out"; fails=$((fails + 1)); fi
}
export PERF_WARN_ONLY=""   # main
way 0 0 "main: a good run is green, nothing measured again"          "perf-gate: passed"            "$(open 11)
$E" "" ""
way 0 2 "main: over the line once, then fine: green"                 "median of 30.000, 12.000, 13" "$(open 30)
$E" "$(open 12)
$E" "$(open 13)
$E"
way 3 2 "main: over the line in all three: red"                      "testOpen: Clock Monotonic Time 31.000" "$(open 30)
$E" "$(open 31)
$E" "$(open 32)
$E"
way 0 2 "main: no number, then two good ones: green"                 "median of 12.000, 13.000"     "$silent
$E" "$(open 12)
$E" "$(open 13)
$E"
way 3 2 "main: no number in all three: red"                          "testOpen: did not run or reported nothing" "$silent
$E" "$silent
$E" "$silent
$E"
way 3 2 "main: no number, then over the line: red"                   "testOpen: Clock Monotonic Time 31.500" "$silent
$E" "$(open 31)
$E" "$(open 32)
$E"
export PERF_WARN_ONLY=1    # a pull request
way 0 2 "pull request: over the line in all three: a warning on top" "> [!WARNING]"                 "$(open 30)
$E" "$(open 31)
$E" "$(open 32)
$E"
way 0 2 "pull request: the run's page names the test"                "::warning title=Performance, over the line::testOpen: did not run" "$silent
$E" "$silent
$E" "$silent
$E"
way 0 0 "pull request: a good run warns of nothing"                  "perf-gate: passed"            "$(open 11)
$E" "" ""
way 1 0 "pull request: a crash and no number: red at once"           "crashed, and no number from testOpen" "$crash
$E" "" ""
way 1 2 "pull request: a crash in a re-run: red"                     "perf-rerun-2.log: the app or the test runner crashed" "$(open 30)
$E" "$(open 31)
$E" "$crash
$E"
way 1 0 "pull request: xcodebuild did not end: red"                  "perf.log: xcodebuild did not end" "$(open 30)" "" ""
way 1 2 "pull request: a re-run did not end: red"                    "perf-rerun-1.log: xcodebuild did not end" "$(open 30)
$E" "" "$(open 31)
$E"
way 1 0 "pull request: a metric without a baseline: red"             "testNew: Clock Monotonic Time has no baseline" "$(open 11)
$(m testNew "Clock Monotonic Time" 5)
$E" "" ""
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
