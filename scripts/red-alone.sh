#!/usr/bin/env bash
# Run each red test of this CI job once more, alone, at the end of the job, and say whether it is
# red or only unsteady (#638, part 2). A rerun of the job waits until the whole run has ended,
# hours later on a full run, so it happens here, in the same job, on the same simulator.
#
#   scripts/red-alone.sh [log …]      default build/test.log build/test-rest.log build/ui.log, those that exist
#
# Per test, from xcodebuild's result lines in the logs:
#   - failed, and passed in xcodebuild's own retry (-retry-tests-on-failure): "unsteady
#     (green in the retry)", not run again
#   - failed for good: run alone (build.sh test with UNIT_ONLY, build.sh ui with UI_ONLY, into
#     build/alone-<n>.log, so the first logs and build/ui.xcresult stay), then "red alone" or
#     "unsteady (green alone)"
#   - started, and no result at all (the app or its runner was killed: memory, a crash): run alone
#     too, then "aborted, no result (green alone)" or "(red alone)", an error either way: a crash
#     must never read as a wobble (2026-12-29)
# At most RED_ALONE_MAX tests (default 5) are run again; with more, the job has a bigger problem
# than unsteady tests. Writes build/red-alone.txt (one line: verdict, target, Class/test), the
# job summary and an annotation per test.
#
# **It also decides whether the job is red** (#638: "Green alone … blocks nothing"). RED_STEPS names
# the logs of the test steps that failed ("test ui"); unset (by hand), it exits 0. It exits 0, with a
# warning that names the tests, only when all of this holds, and 1 otherwise:
#   - every red test passed alone, at its first try, and there are at most UNSTEADY_MAX (default 3)
#   - each failed step has a log that xcodebuild ended itself, with a red test in it that explains it
#   - no crash, no test over its time limit, and no planned test that never ran
#   - RED_STAYS_RED is not 1 (a run of named tests: there the tests themselves are the question)
#
# RED_ALONE_BUILD names another build.sh (test-red-alone.sh).
set -uo pipefail
max="${RED_ALONE_MAX:-5}"
build_sh="${RED_ALONE_BUILD:-scripts/build.sh}"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
out=build/red-alone.txt
mkdir -p build
: > "$out"

# The job's verdict (see above). $1: why it stays red, if already known.
unsteady=()
decide() {
    local why="$1" name log test
    [[ -n "${RED_STEPS+set}" ]] || exit 0
    [[ -n "$why" || "${RED_STAYS_RED:-}" != 1 ]] || why="a run of named tests forgives none"
    for name in $RED_STEPS; do
        [[ -z "$why" ]] || break
        log="build/$name.log"
        if [[ ! -f "$log" ]]; then why="the failed step left no $log"
        elif ! grep -qE '^\*\* TEST (EXECUTE )?FAILED \*\*' "$log"; then why="$log does not end with a finished test run"
        elif [[ -f "build/$name.not-run" ]]; then why="tests of $log never ran"
        elif grep -qE 'Restarting after unexpected exit|exceeded execution time allowance|encountered an error|error: .*(crashed|is not running)' "$log"; then
            why="$log shows a crash or a test over its time limit"
        else
            # A step whose tests all passed in the end failed for another reason.
            why="no red test in $log explains the failed step"
            for test in ${unsteady[@]+"${unsteady[@]}"}; do
                if grep -qF "Test Case '-[$test]' failed" "$log"; then why=""; break; fi
            done
        fi
    done
    [[ -n "$why" || -n "${RED_STEPS// /}" ]] || why="no step named"
    if [[ -z "$why" ]] && (( ${#unsteady[@]} > ${UNSTEADY_MAX:-3} )); then
        why="${#unsteady[@]} unsteady tests, more than ${UNSTEADY_MAX:-3}"
    fi
    if [[ -n "$why" ]]; then
        echo "red-alone: the job stays red: $why"
        { echo; echo "**The job stays red:** $why."; } >> "$summary"
        exit 1
    fi
    local names; names="$(printf '%s, ' "${unsteady[@]}")"; names="${names%, }"
    note warning "Green with unsteady tests" "red in the run, green alone: $names. They block nothing, but belong on the list in #694."
    { echo; echo "**Green with unsteady tests** (red in the run, green alone): $names. They belong on the list in #694."; } >> "$summary"
    exit 0
}

note() { # level title text
    echo "$3"
    [[ "${GITHUB_ACTIONS:-}" != true ]] || echo "::$1 title=$2::$3"
}

logs=("$@")
if (( ${#logs[@]} == 0 )); then
    for log in build/test.log build/test-rest.log build/ui.log; do [[ -f "$log" ]] && logs+=("$log"); done
fi
(( ${#logs[@]} > 0 )) || { echo "red-alone: no test log"; decide "no test log"; }

# "Target Class test passed|failed" for every result line, in order. bash 3.2 (macOS): no
# associative arrays, so the verdicts come from grep over this list.
results="$(cat "${logs[@]}" |
    sed -nE "s/.*Test Case '-\[([A-Za-z0-9_]+)\.([A-Za-z0-9_]+) (test[A-Za-z0-9_]*)\]' (passed|failed).*/\1 \2 \3 \4/p")"
red="$(awk '$4 == "failed" { k = $1 " " $2 " " $3; if (!seen[k]++) print k }' <<<"$results")"
# Started, and no result line of any kind: skipped and "exceeded execution time allowance" are ends.
aborted="$(cat "${logs[@]}" | sed -nE "s/.*Test Case '-\[([A-Za-z0-9_]+)\.([A-Za-z0-9_]+) (test[A-Za-z0-9_]*)\]' (started|passed|failed|skipped|exceeded).*/\1 \2 \3 \4/p" |
    awk '{ k = $1 " " $2 " " $3 } $4 == "started" { if (!(k in o)) { o[k] = ++n; key[n] = k } ; next } { done[k] = 1 }
         END { for (i = 1; i <= n; i++) if (!(key[i] in done)) print key[i] }')"
red="$( { [[ -z "$red" ]] || sed 's/$/ red/' <<<"$red"; [[ -z "$aborted" ]] || sed 's/$/ aborted/' <<<"$aborted"; } )"
[[ -n "$red" ]] || { echo "red-alone: no red test in ${logs[*]}"; decide "a test step failed without a red test"; }

# One test alone, without xcodebuild's own retry: green means green at the first try.
alone() { # env of the test, kind
    env -u UI_TESTS_FILE "$1" NO_RETRY=1 RESULT_NAME="alone-$n" "$build_sh" "$2" </dev/null
}
stays=""
{ echo "### Red tests, once more alone"; echo; echo "| Test | Verdict |"; echo "|---|---|"; } >> "$summary"
n=0
while read -r target class test how; do
    name="$class/$test"
    last="$(grep -F "$target $class $test " <<<"$results" | tail -1 | cut -d' ' -f4)"
    if [[ "$how" == red && "$last" == passed ]]; then
        verdict="unsteady (green in the retry)"
        note warning "Unsteady test" "$target.$name: $verdict"
    else
        n=$((n + 1))
        if (( n > max )); then
            verdict="not run again (more than $max red tests)"
            stays="$name was not run again"
            note error "Red test" "$target.$name: $verdict"
        else
            case "$target" in
            AppTests) kind=test; only="UNIT_ONLY=$name" ;;
            UITests) kind=ui; only="UI_ONLY=$name" ;;
            *) kind="" ;;
            esac
            if [[ -z "$kind" ]]; then
                verdict="not run again ($target has no single-test run)"
                stays="$name was not run again"
                note error "Red test" "$target.$name: $verdict"
            else
                echo "red-alone: $target.$name, alone ($(date '+%H:%M:%S'))"
                # stdin from /dev/null: xcodebuild must not read the rest of the list.
                if [[ "$how" == aborted ]]; then
                    stays="$name was aborted"
                    if alone "$only" "$kind"; then
                        verdict="aborted, no result (green alone)"
                    else
                        verdict="aborted, no result (red alone)"
                    fi
                    note error "Aborted test" "$target.$name: $verdict; log build/alone-$n.log"
                elif alone "$only" "$kind"; then
                    verdict="unsteady (green alone)"
                    # Green, but skipped: that proves nothing.
                    if grep -qF "Test Case '-[$target.$class $test]' passed" "build/alone-$n.log" 2>/dev/null; then
                        unsteady+=("$target.$class $test")
                    else
                        verdict="not run again (no result alone)"
                        stays="$name gave no result alone"
                    fi
                    note warning "Unsteady test" "$target.$name: $verdict; log build/alone-$n.log"
                else
                    verdict="red alone"
                    grep -qF "Test Case '-[$target.$class $test]' failed" "build/alone-$n.log" 2>/dev/null ||
                        verdict="not run again (no result alone)"
                    stays="$name is not green alone"
                    note error "Red alone" "$target.$name: $verdict; log build/alone-$n.log"
                fi
            fi
        fi
    fi
    echo "$verdict|$target|$name" >> "$out"
    echo "| \`$target.$name\` | $verdict |" >> "$summary"
done <<<"$red"
echo "red-alone: $(wc -l < "$out" | tr -d ' ') red tests, verdicts in $out"
decide "$stays"
