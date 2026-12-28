#!/usr/bin/env bash
# Tests for ci-hosted-mac.py with made-up GitHub answers (RUNS_JSON, JOBS_DIR). Runs in the job
# "Pick a runner" beside the other script tests, and by hand: scripts/test-ci-hosted-mac.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0

run_() { # id workflow event branch status
    printf '{"id":%s,"path":".github/workflows/%s","event":"%s","head_branch":"%s","status":"%s","html_url":"https://github.com/r/actions/runs/%s"}' "$1" "$2" "$3" "$4" "$5" "$1"
}
job() { # name label status
    printf '{"name":"%s","labels":["%s"],"status":"%s"}' "$1" "$2" "$3"
}
# setup <runs…> — each run as "id|workflow|event|branch|status|job;job"; a job as "name,label,status"
setup() {
    local d="$tmp/$RANDOM"; mkdir -p "$d/jobs"; local runs=() r id wf ev br st jobs js j
    for r in "$@"; do
        IFS='|' read -r id wf ev br st jobs <<<"$r"
        runs+=("$(run_ "$id" "$wf" "$ev" "$br" "$st")")
        js=(); parts=()
        IFS=';' read -ra parts <<<"$jobs"
        for j in ${parts[@]+"${parts[@]}"}; do [[ -n "$j" ]] && { IFS=',' read -r n l s <<<"$j"; js+=("$(job "$n" "$l" "$s")"); }; done
        (IFS=,; echo "{\"jobs\":[${js[*]-}]}") > "$d/jobs/$id.json"
    done
    (IFS=,; echo "{\"workflow_runs\":[${runs[*]}]}") > "$d/runs.json"
    dir="$d"
}
# check <description> <mode> <wanted go=…> <text in stderr or ""> [MAX_WAIT]
check() {
    local what="$1" mode="$2" want="$3" text="$4" max="${5:-0}"
    : > "$dir/summary"
    GITHUB_REPOSITORY=r GITHUB_RUN_ID=500 RUNS_JSON="$dir/runs.json" JOBS_DIR="$dir/jobs" MAX_WAIT="$max" POLL=1 \
        GITHUB_STEP_SUMMARY="$dir/summary" python3 "$here/ci-hosted-mac.py" "$mode" > "$dir/out" 2> "$dir/err"
    if [[ "$(cat "$dir/out")" == "$want" ]] && { [[ -z "$text" ]] || grep -qF -- "$text" "$dir/err"; }; then
        echo "ok    $what"
    else
        echo "FAIL  $what"; echo "      out: $(cat "$dir/out")"; sed 's/^/      err: /' "$dir/err"; fails=$((fails + 1))
    fi
}

setup "400|build.yml|push|main|in_progress|Build,mac-studio,in_progress"
check "perf: nothing on xcode-27: go" perf "go=true" "GitHub's Mac is free"
check "release: nothing on xcode-27: go" release "go=true" "GitHub's Mac is free"

setup "400|perf.yml|pull_request|ai/x|in_progress|Performance tests,xcode-27,in_progress"
check "perf: another run's job on xcode-27: waits, then skipped (not red)" perf "go=false" "waits: \"Performance tests\" of perf.yml on ai/x"
grep -qF "Skipped: waited 0 min for GitHub's Mac" "$dir/summary" && echo "ok    perf: the skip and its reason go into the job summary" \
    || { echo "FAIL  perf: the skip and its reason go into the job summary"; fails=$((fails + 1)); }
check "release: another run's job on xcode-27: waits, then goes on anyway" release "go=true" "goes on now"

setup "400|perf.yml|pull_request|ai/x|in_progress|Performance tests,xcode-27,queued"
check "perf: a job queued for xcode-27 counts too" perf "go=false" "is queued on xcode-27"

setup "400|build.yml|push|v1.3.0-rc1|in_progress|Tests (1/4),mac-studio,in_progress"
check "perf: a release run waits or runs: no measurement starts" perf "go=false" "the release run v1.3.0-rc1"
check "release: a release run of its own kind does not hold it (only xcode-27 jobs do)" release "go=true" ""

setup "400|build.yml|pull_request|v1-fix|in_progress|"
check "perf: a pull request from a branch named v1… is no release run" perf "go=true" ""
setup "400|build.yml|push|vbranch|in_progress|"
check "perf: a push to a branch v… without a digit is no release run" perf "go=true" ""

setup "400|perf.yml|pull_request|ai/older|in_progress|Wait a minute for later pushes,ubuntu-latest,in_progress"
check "perf: an older performance run that still waits goes first" perf "go=false" "the older performance run on ai/older"
setup "600|perf.yml|pull_request|ai/newer|in_progress|Wait a minute for later pushes,ubuntu-latest,in_progress"
check "perf: a newer one does not hold it back" perf "go=true" ""

setup "500|perf.yml|pull_request|ai/me|in_progress|Performance tests,xcode-27,queued"
check "own run: not counted" perf "go=true" ""

setup "400|perf.yml|pull_request|ai/x|completed|Performance tests,xcode-27,completed"
check "a finished run does not count" perf "go=true" ""

setup "400|build.yml|push|main|in_progress|TestFlight (beta app),xcode-27,in_progress"
check "release: the beta upload on xcode-27 holds the live upload back" release "go=true" "TestFlight (beta app)"

# The wait ends as soon as the Mac is free.
setup "400|perf.yml|pull_request|ai/x|in_progress|Performance tests,xcode-27,in_progress"
( sleep 2; echo '{"jobs":[{"name":"Performance tests","labels":["xcode-27"],"status":"completed"}]}' > "$dir/jobs/400.json" ) &
check "perf: goes once the other job is done, and says how long it waited" perf "go=true" "GitHub's Mac is free after 0 min of waiting" 60
wait

dir="$tmp/broken"; mkdir -p "$dir/jobs"; echo "not json" > "$dir/runs.json"
check "garbage from GitHub: goes on" perf "go=true" "no answer from GitHub"
rm -f "$dir/runs.json"
check "no answer at all: goes on" release "go=true" "no answer from GitHub"

if (( fails )); then echo "$fails failed"; exit 1; fi
echo "all passed"
