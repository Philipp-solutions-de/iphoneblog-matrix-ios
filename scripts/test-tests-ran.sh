#!/usr/bin/env bash
# Tests for tests-ran.py and for build.sh's run(), which calls it after every test run: a run
# that ran no test, or whose filter matched nothing, is red (#638). Made-up logs and a stand-in
# for xcodebuild. Runs in the job "Pick a runner" beside the other script tests, and by hand:
# scripts/test-tests-ran.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
line() { echo "Test Case '-[$1.$2 $3]' $4 (1.000 seconds)."; }
ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; sed 's/^/      /' "$tmp/out"; fails=$((fails + 1)); }

# check <description> <want exit 0|1> <text the output must hold> <env…> -- <filters…> ; log in $tmp/ui.log
check() {
    local what="$1" want="$2" text="$3"; shift 3
    local envs=()
    while [[ $# -gt 0 && "$1" != -- ]]; do envs+=("$1"); shift; done
    shift
    : > "$tmp/summary"
    env ${envs[@]+"${envs[@]}"} GITHUB_STEP_SUMMARY="$tmp/summary" \
        python3 "$here/tests-ran.py" "$tmp/ui.log" "$@" > "$tmp/out" 2>&1
    local got=$?
    if [[ "$got" == "$want" ]] && grep -qF -- "$text" "$tmp/out"; then ok "$what"; else bad "$what (exit $got)"; fi
}
log() { printf '%s\n' "$@" > "$tmp/ui.log"; }

log "Test Suite 'Selected tests' started" "** TEST EXECUTE SUCCEEDED **"
check "no test ran: red" 1 "no test ran" --
check "no test ran, with a filter: red, names it" 1 "matched no test: UITests/A/testOne" -- UITests/A/testOne
check "no test ran on purpose (ALLOW_NO_TESTS=1): green" 0 "0 tests" ALLOW_NO_TESTS=1 --
check "ALLOW_NO_TESTS does not excuse a filter that matched nothing" 1 "matched no test" ALLOW_NO_TESTS=1 -- UITests/A

log "$(line UITests A testOne passed)" "$(line UITests A testTwo failed)" "$(line UITests B testThree skipped)"
check "tests ran: green, with the count" 0 "3 tests, 1 passed, 1 failed, 1 skipped" --
check "every filter matched: green" 0 "3 tests" -- UITests/A/testOne "UITests/A/testTwo()" UITests/B
check "a class filter matches its tests" 0 "3 tests" -- UITests/A
check "a filter without the target prefix (the list of 2026-12-28) is red" 1 "A/testOne" -- A/testOne
check "one filter of three matched nothing: red, names only it" 1 "1 of 3 filters matched no test: UITests/A/testGone" \
    -- UITests/A/testOne UITests/A/testGone UITests/B
grep -qF "Tests run (ui): 3 tests" "$tmp/summary" && ok "the count goes into the job summary" || bad "the count goes into the job summary"

log "Test case 'AppTests.C/testFour()' passed on 'Clone 1 of iPhone 17 Pro' (0.100 seconds)"
check "parallel runs' lines count too" 0 "1 tests, 1 passed" -- AppTests/C/testFour

# A test that crashes the app has a start and no result (2026-12-28: "41 passed, 0 failed" over a red run).
log "$(line AppTests A testOne passed)" "Test Case '-[AppTests.A testCrash]' started." "Assertion failed: boom" \
    "Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches." \
    "Failing tests:" "	A.testCrash()" "** TEST FAILED **"
check "a crashed test counts as crashed" 0 "2 tests, 1 passed, 0 failed, 1 crashed" --
check "and is named" 0 "crashed (started, no result): A/testCrash" --
check "a filter on the crashed test matched it" 0 "2 tests" -- AppTests/A/testCrash
log "Test Case '-[AppTests.A testCrash]' started." "Test Case '-[AppTests.A testNext]' started." \
    "$(line AppTests A testNext passed)" "Test Case '-[AppTests.A testLast]' started."
check "a start followed by the next start, and a start at the end, are crashes" 0 "3 tests, 1 passed, 0 failed, 2 crashed" --
log "Test case 'AppTests.C/testFour()' started on 'Clone 1 of iPhone 17 Pro'" \
    "Test case 'AppTests.C/testFive()' started on 'Clone 2 of iPhone 17 Pro'" \
    "Test case 'AppTests.C/testFour()' passed on 'Clone 1 of iPhone 17 Pro' (0.100 seconds)"
check "parallel: a start without a result is a crash" 0 "crashed (started, no result): C/testFive" --
# A test over its time limit (build.sh, TEST_TIME_LIMIT): Xcode's own line, from the proof of
# 2026-12-28 (a test that slept 300 s under a 60 s limit; the next one ran and passed).
log "Test Case '-[UITests.HangProofUITests testAHangsPastTheLimit]' started." \
    "Test Case '-[UITests.HangProofUITests testAHangsPastTheLimit]' exceeded execution time allowance of 1 Minute. The test may have hung; check Xcode's test report for additional diagnostics." \
    "Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches." \
    "$(line UITests HangProofUITests testBRunsAfterTheHang passed)"
check "a test over its time limit is red and the next runs" 0 "2 tests, 1 passed, 0 failed, 1 crashed" --
check "and is named for its time limit" 0 "over its time limit (hung?): HangProofUITests/testAHangsPastTheLimit" --

# build.sh's own run(), taken out of build.sh, with xcodebuild and the priority helpers stood in.
sed -n '/^run() {$/,/^}$/p' "$here/build.sh" > "$tmp/run.sh"
[[ -s "$tmp/run.sh" ]] || { echo "FAIL  run() not found in build.sh"; exit 1; }
cat > "$tmp/harness.sh" <<EOF
lower_start() { :; }; lower_stop() { :; }; red_at_once() { cat; }
lowprio() { "\$@"; }
xcodebuild() { cat "$tmp/fake.log"; return \${FAKE_STATUS:-0}; }
here="$here/.."
. "$tmp/run.sh"
cd "$tmp/w"
run "\$@"
EOF
mkdir -p "$tmp/w/build"
# runs <description> <want exit> <fake status> <fake log line or ""> <run args…>
runs() {
    local what="$1" want="$2" status="$3" fake="$4"; shift 4
    printf '%s\n' "$fake" > "$tmp/fake.log"
    FAKE_STATUS="$status" bash "$tmp/harness.sh" "$@" > "$tmp/out" 2>&1
    local got=$?
    [[ "$got" == "$want" ]] && ok "$what" || bad "$what (exit $got, wanted $want)"
}
runs "run(): xcodebuild green with no test is red" 1 0 "** TEST EXECUTE SUCCEEDED **" ui -xctestrun x test-without-building
runs "run(): a filter that matched nothing is red" 1 0 "$(line UITests A testOne passed)" \
    ui -only-testing:UITests/A/testOne -only-testing:UITests/A/testGone test-without-building
runs "run(): every filter matched is green" 0 0 "$(line UITests A testOne passed)" \
    ui -only-testing:UITests/A/testOne test-without-building
runs "run(): xcodebuild's own red stays its exit code" 65 65 "$(line UITests A testOne failed)" ui test
runs "run(): a build is not a test run" 0 0 "** BUILD SUCCEEDED **" build -scheme x build
ALLOW_NO_TESTS=1 runs "run(): ALLOW_NO_TESTS=1 keeps an empty run green" 0 0 "" ui test

# A failed build-for-testing leaves build/products-incomplete; TEST_WITHOUT_BUILDING then refuses
# the older products (the two empty runs of 2026-12-28 tested a bundle from the day before).
sed -n '/^set_test_args() {/,/^}$/p' "$here/build.sh" > "$tmp/args.sh"
mkdir -p "$tmp/p/build/DerivedData/Build/Products"
: > "$tmp/p/build/DerivedData/Build/Products/UITests_iphonesimulator.xctestrun"
args() { (cd "$tmp/p" && device=x TEST_WITHOUT_BUILDING=1 bash -c ". '$tmp/args.sh'; set_test_args UITests" > "$tmp/out" 2>&1); }
args && ok "older products without a mark: used" || bad "older products without a mark: used"
echo "build-for-testing did not finish" > "$tmp/p/build/products-incomplete"
if args; then bad "after a failed build-for-testing: refused"
elif grep -qF "last build-for-testing failed" "$tmp/out"; then ok "after a failed build-for-testing: refused, and it says why"
else bad "after a failed build-for-testing: refused, and it says why"; fi
grep -qF 'echo "build-for-testing did not finish' "$here/build.sh" && grep -qF 'rm -f build/products-incomplete' "$here/build.sh" \
    && ok "build-for-testing sets the mark first and clears it at the end" || bad "build-for-testing sets the mark first and clears it at the end"

if (( fails )); then echo "$fails failed"; exit 1; fi
echo "all passed"
