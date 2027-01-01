#!/usr/bin/env bash
# Tests for red-alone.sh, with made-up logs and a stand-in for build.sh that only records how it
# was called. Runs in the job "Pick a runner" beside the other script tests, and by hand:
# scripts/test-red-alone.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
# The stand-in: green for the tests named in $tmp/green-alone, red otherwise.
cat > "$tmp/build.sh" <<'STUB'
#!/usr/bin/env bash
echo "$1 UNIT_ONLY=${UNIT_ONLY:-} UI_ONLY=${UI_ONLY:-} RESULT_NAME=${RESULT_NAME:-} UI_TESTS_FILE=${UI_TESTS_FILE:-unset}" >> "$STUB_CALLS"
name="${UI_ONLY:-$UNIT_ONLY}"; target=UITests; [[ -n "${UI_ONLY:-}" ]] || target=AppTests
[[ "${STUB_ALONE:-}" != broken ]] || exit 1
word=failed; ! grep -qxF "$name" "$STUB_GREEN" 2>/dev/null || word="${STUB_ALONE:-passed}"
echo "Test Case '-[$target.${name/\// }]' $word (1.000 seconds)." > "build/$RESULT_NAME.log"
[[ "$word" != failed ]]
STUB
chmod +x "$tmp/build.sh"
line() { echo "Test Case '-[$1.$2 $3]' $4 (1.000 seconds)."; }

# case <description> <expected verdicts file> <green-alone names> <log lines…>
case_() {
    local what="$1" want="$2" green="$3"; shift 3
    local dir="$tmp/$RANDOM"; mkdir -p "$dir/build"
    printf '%s\n' "$@" > "$dir/build/ui.log"
    printf '%s\n' $green > "$dir/green"
    : > "$dir/calls"
    (cd "$dir" && STUB_CALLS="$dir/calls" STUB_GREEN="$dir/green" RED_ALONE_BUILD="$tmp/build.sh" \
        RED_ALONE_MAX=2 UI_TESTS_FILE=build/ui-shard.txt GITHUB_ACTIONS=true GITHUB_STEP_SUMMARY="$dir/summary" \
        "$here/red-alone.sh" > "$dir/out" 2>&1)
    local got; got="$(cat "$dir/build/red-alone.txt")"
    if [[ "$got" == "$want" ]]; then echo "ok    $what"
    else echo "FAIL  $what"; echo "      wanted: $want"; echo "      got:    $got"; sed 's/^/      /' "$dir/out"; fails=$((fails + 1)); fi
    last_dir="$dir"
}
expect_in() { # file text description
    if grep -qF -- "$2" "$last_dir/$1"; then echo "ok    $3"; else echo "FAIL  $3"; sed 's/^/      /' "$last_dir/$1"; fails=$((fails + 1)); fi
}

case_ "all green: nothing to do" "" "" \
    "$(line UITests A testOne passed)"
expect_in out "no red test" "and it says so"
case_ "green in xcodebuild's retry: unsteady, not run again" "unsteady (green in the retry)|UITests|A/testOne" "" \
    "$(line UITests A testOne failed)" "$(line UITests A testOne passed)"
[[ ! -s "$last_dir/calls" ]] && echo "ok    and build.sh was not called" || { echo "FAIL  build.sh was called"; fails=$((fails + 1)); }
expect_in out "::warning title=Unsteady test::UITests.A/testOne" "a warning on the run's page"
case_ "red twice, green alone: unsteady" "unsteady (green alone)|UITests|A/testOne" "A/testOne" \
    "$(line UITests A testOne failed)" "$(line UITests A testOne failed)"
expect_in calls "ui UNIT_ONLY= UI_ONLY=A/testOne RESULT_NAME=alone-1 UI_TESTS_FILE=unset" "alone: UI_ONLY, its own log, no shard file"
case_ "red alone: red" "red alone|UITests|A/testOne" "" \
    "$(line UITests A testOne failed)" "$(line UITests A testOne failed)"
expect_in out "::error title=Red alone::UITests.A/testOne" "an error on the run's page"
expect_in summary "| \`UITests.A/testOne\` | red alone |" "a row in the job summary"
case_ "a red unit test runs alone with UNIT_ONLY" "red alone|AppTests|B/testTwo" "" \
    "$(line AppTests B testTwo failed)"
expect_in calls "test UNIT_ONLY=B/testTwo UI_ONLY= RESULT_NAME=alone-1" "build.sh test, UNIT_ONLY"
case_ "unit and UI log together, in order" "red alone|AppTests|B/testTwo
unsteady (green alone)|UITests|A/testOne" "A/testOne" \
    "$(line AppTests B testTwo failed)" "$(line UITests A testOne failed)"
case_ "more than RED_ALONE_MAX: the rest is not run again" "red alone|UITests|A/testT1
red alone|UITests|A/testT2
not run again (more than 2 red tests)|UITests|A/testT3" "" \
    "$(line UITests A testT1 failed)" "$(line UITests A testT2 failed)" "$(line UITests A testT3 failed)"
case_ "an unknown target is named, not run" "not run again (IntegrationTests has no single-test run)|IntegrationTests|C/testThree" "" \
    "$(line IntegrationTests C testThree failed)"
case_ "other lines and passed tests are left alone" "red alone|UITests|A/testOne" "" \
    "error: something" "$(line UITests Z testOther passed)" "$(line UITests A testOne failed)" "** TEST FAILED **"

# **A test that started and gave no result** (the app or its runner was killed, 2026-12-29): run
# alone too, and named as aborted either way, never as unsteady: a crash must not pass for a wobble.
started() { echo "Test Case '-[$1.$2 $3]' started."; }
case_ "started, no result, green alone: still aborted" "aborted, no result (green alone)|UITests|A/testOne" "A/testOne" \
    "$(started UITests A testOne)" "$(started UITests B testTwo)" "$(line UITests B testTwo passed)"
expect_in calls "ui UNIT_ONLY= UI_ONLY=A/testOne RESULT_NAME=alone-1" "it runs alone"
expect_in out "::error title=Aborted test::UITests.A/testOne" "an error, not a warning"
if grep -q "nsteady" "$last_dir/out" "$last_dir/summary"; then echo "FAIL  an aborted test is called unsteady"; fails=$((fails + 1)); else echo "ok    never called unsteady"; fi
case_ "started, no result, red alone" "aborted, no result (red alone)|UITests|A/testOne" "" \
    "$(started UITests A testOne)"
case_ "started and skipped, or over its time limit: not aborted" "" "" \
    "$(started UITests A testOne)" "$(line UITests A testOne skipped)" \
    "$(started UITests A testTwo)" "Test Case '-[UITests.A testTwo]' exceeded execution time allowance of 8 Minutes."
case_ "a red test and an aborted one" "red alone|UITests|A/testOne
aborted, no result (red alone)|UITests|A/testTwo" "" \
    "$(started UITests A testOne)" "$(line UITests A testOne failed)" "$(started UITests A testTwo)"

# **The job's verdict** (#638): green only when every red test was green alone.
# verdict <description> <exit code> <text in the output> <RED_STEPS> <green-alone names> <files: name=content …>
verdict() {
    local what="$1" want="$2" text="$3" steps="$4" green="$5" got=0 f; shift 5
    local dir="$tmp/v$RANDOM$RANDOM"; mkdir -p "$dir/build"
    for f in "$@"; do printf '%s\n' "${f#*=}" > "$dir/build/${f%%=*}"; done
    printf '%s\n' $green > "$dir/green"
    (cd "$dir" && STUB_CALLS="$dir/calls" STUB_GREEN="$dir/green" RED_ALONE_BUILD="$tmp/build.sh" RED_STEPS="$steps" \
        GITHUB_ACTIONS=true GITHUB_STEP_SUMMARY="$dir/summary" "$here/red-alone.sh" > "$dir/out" 2>&1) || got=$?
    if [[ "$got" == "$want" ]] && grep -qF -- "$text" "$dir/out"; then echo "ok    verdict: $what"
    else echo "FAIL  verdict: $what (exit $got, wanted $want and \"$text\")"; sed 's/^/      /' "$dir/out"; fails=$((fails + 1)); fi
}
end="** TEST EXECUTE FAILED **"
one="$(line UITests A testOne failed)"; unit="$(line AppTests B testTwo failed)"
verdict "one test green alone: green, and named" 0 "::warning title=Green with unsteady tests::red in the run, green alone: UITests.A testOne." \
    "  ui" "A/testOne" "ui.log=$one
$end"
verdict "a unit and a UI test, both green alone" 0 "AppTests.B testTwo, UITests.A testOne" "test  ui" "A/testOne B/testTwo" "test.log=$unit
$end" "ui.log=$one
$end"
verdict "red alone" 1 "A/testOne is not green alone" "ui" "" "ui.log=$one
$end"
verdict "one green alone, one not" 1 "stays red" "test ui" "A/testOne" "test.log=$unit
$end" "ui.log=$one
$end"
many() { local i; for i in $(seq "$1"); do line UITests A "testT$i" failed; done; echo "$end"; }
verdict "three unsteady tests: green" 0 "Green with unsteady" "ui" "A/testT1 A/testT2 A/testT3" "ui.log=$(many 3)"
verdict "four: red" 1 "4 unsteady tests, more than 3" "ui" "A/testT1 A/testT2 A/testT3 A/testT4" "ui.log=$(many 4)"
verdict "a crash beside it" 1 "a crash" "ui" "A/testOne" "ui.log=$one
Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.
$end"
verdict "the app crashed under the red test" 1 "a crash" "ui" "A/testOne" "ui.log=A.swift:3: error: -[UITests.A testOne] : the.app crashed in closure
$one
$end"
verdict "a test over its time limit beside it" 1 "time limit" "ui" "A/testOne" "ui.log=$one
Test Case '-[UITests.A testLong]' exceeded execution time allowance of 8 Minutes.
$end"
verdict "a test without a result, green alone" 1 "A/testOne was aborted" "ui" "A/testOne" "ui.log=$(started UITests A testOne)
$end"
verdict "the step was stopped at its limit" 1 "does not end with a finished test run" "ui" "A/testOne" "ui.log=$one"
verdict "planned tests never ran" 1 "never ran" "ui" "A/testOne" "ui.log=$one
$end" "ui.not-run="
verdict "the step failed, but its tests passed in the retry" 1 "explains the failed step" "ui" "" "ui.log=$one
$(line UITests A testOne passed)
$end"
verdict "one step is explained, the other is not" 1 "no build/test-rest.log" "test test-rest" "B/testTwo" "test.log=$unit
$end"
verdict "a failed step without a red test" 1 "without a red test" "test" "" "test.log=error: no simulator"
verdict "a failed step without a log" 1 "no test log" "test" ""
STUB_ALONE=skipped verdict "skipped alone" 1 "gave no result alone" "ui" "A/testOne" "ui.log=$one
$end"
STUB_ALONE=broken verdict "the repeat did not come about" 1 "not run again (no result alone)" "ui" "A/testOne" "ui.log=$one
$end"
RED_STAYS_RED=1 verdict "named tests" 1 "named tests forgives none" "ui" "A/testOne" "ui.log=$one
$end"

# **In a green job** ("Tests that were green only on their second try": RED_ALONE_MAX=0, no RED_STEPS)
# such a test is named, nothing runs again, and the job stays green.
green_job() { # description, text in the output, log lines…
    local what="$1" want="$2" dir="$tmp/$RANDOM" code=0; shift 2
    mkdir -p "$dir/build"; printf '%s\n' "$@" > "$dir/build/ui.log"; : > "$dir/calls"
    (cd "$dir" && env -u RED_STEPS STUB_CALLS="$dir/calls" STUB_GREEN=/dev/null RED_ALONE_BUILD="$tmp/build.sh" RED_ALONE_MAX=0 \
        GITHUB_ACTIONS=true GITHUB_STEP_SUMMARY="$dir/summary" "$here/red-alone.sh" > "$dir/out" 2>&1) || code=$?
    if (( code == 0 )) && grep -qF -- "$want" "$dir/out" && [[ ! -s "$dir/calls" ]]; then echo "ok    a green job: $what"
    else echo "FAIL  a green job: $what (exit $code)"; sed 's/^/      /' "$dir/out"; fails=$((fails + 1)); fi
}
green_job "green on the second try is named" "::warning title=Unsteady test::UITests.A/testOne: unsteady (green in the retry)" \
    "$(line UITests A testOne failed)" "$(line UITests A testOne passed)" "$end"
green_job "all green at once: nothing to name" "no red test" "$(line UITests A testOne passed)" "$end"

(( fails == 0 )) || { echo "$fails failed"; exit 1; }
echo "all passed"
