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
grep -qxF "${UI_ONLY:-$UNIT_ONLY}" "$STUB_GREEN" 2>/dev/null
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

(( fails == 0 )) || { echo "$fails failed"; exit 1; }
echo "all passed"
