#!/usr/bin/env bash
# Tests for ci-hosted-mac.py with made-up GitHub answers (RUNS_JSON, JOBS_DIR). Runs in the job
# "Pick a runner" beside the other script tests, and by hand: scripts/test-ci-hosted-mac.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0

run_() { # id workflow event branch status title
    printf '{"id":%s,"path":".github/workflows/%s","event":"%s","head_branch":"%s","status":"%s","html_url":"https://github.com/r/actions/runs/%s","display_title":"%s"}' "$1" "$2" "$3" "$4" "$5" "$1" "${6:-}"
}
job() { # name label status
    printf '{"name":"%s","labels":["%s"],"status":"%s"}' "$1" "$2" "$3"
}
# setup <runs…> — each run as "id|workflow|event|branch|status|job;job|title"; a job as "name,label,status"
setup() {
    local d="$tmp/$RANDOM"; mkdir -p "$d/jobs"; local runs=() r id wf ev br st jobs title js j
    for r in "$@"; do
        IFS='|' read -r id wf ev br st jobs title <<<"$r"
        runs+=("$(run_ "$id" "$wf" "$ev" "$br" "$st" "$title")")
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
check "nothing on xcode-27: go" perf "go=true" "GitHub's Mac has room"

setup "400|perf.yml|pull_request|ai/x|in_progress|Performance tests,xcode-27,in_progress"
check "one other job on xcode-27: still room, go" perf "go=true" ""

setup "400|build.yml|schedule|main|in_progress|Tests (1/4),xcode-27,in_progress;Tests (2/4),xcode-27,queued"
check "two of ours there already: waits, then skipped (not red)" perf "go=false" "2 of our jobs are on xcode-27 already"
grep -qF "Skipped: waited 0 min for GitHub's Mac" "$dir/summary" && echo "ok    the skip and its reason go into the job summary" \
    || { echo "FAIL  the skip and its reason go into the job summary"; fails=$((fails + 1)); }
check "a queued job counts as one of the two" perf "go=false" "Tests (2/4)\" of build.yml on main (queued)"

setup "400|build.yml|schedule|main|in_progress|Tests (1/4),xcode-27,in_progress" "401|perf.yml|pull_request|ai/y|in_progress|Performance tests,xcode-27,in_progress"
check "two jobs from two runs count together" perf "go=false" "2 of our jobs"
LIMIT=3 check "LIMIT=3: room for a third" perf "go=true" ""

setup "400|build.yml|schedule|main|in_progress|Tests (1/4),mac-studio,in_progress;Tests (2/4),mac-studio,in_progress"
check "jobs on our own Macs do not count" perf "go=true" ""

setup "400|build.yml|push|v1.3.0-rc1|in_progress|Tests (1/4),mac-studio,in_progress"
check "a release run waits or runs: no measurement starts" perf "go=false" "the release run v1.3.0-rc1"
setup "400|build.yml|pull_request|v1-fix|in_progress|"
check "a pull request from a branch named v1… is no release run" perf "go=true" ""
setup "400|build.yml|push|vbranch|in_progress|"
check "a push to a branch v… without a digit is no release run" perf "go=true" ""

setup "400|perf.yml|pull_request|ai/older|in_progress|Wait a minute for later pushes,ubuntu-latest,in_progress"
check "an older performance run that still waits goes first" perf "go=false" "the older performance run on ai/older"
setup "400|perf.yml|pull_request|ai/older|in_progress|Performance tests,xcode-27,completed"
check "an older one that has measured does not hold it back" perf "go=true" ""
setup "600|perf.yml|pull_request|ai/newer|in_progress|Wait a minute for later pushes,ubuntu-latest,in_progress"
check "a newer one does not hold it back" perf "go=true" ""

setup "500|perf.yml|pull_request|ai/me|in_progress|Performance tests,xcode-27,queued" "401|perf.yml|pull_request|ai/x|in_progress|Performance tests,xcode-27,completed"
check "own run: not counted" perf "go=true" ""
setup "400|build.yml|schedule|main|completed|Tests (1/4),xcode-27,completed;Tests (2/4),xcode-27,completed"
check "a finished run does not count" perf "go=true" ""

# Named tests on GitHub's Mac: two such runs at most.
named="Named UI tests on GitHub's Mac"
setup "400|build.yml|workflow_dispatch|ai/a|in_progress|Named UI tests,xcode-27,in_progress|$named"
check "one named run there: room for a second" named "go=true" ""
setup "400|build.yml|workflow_dispatch|ai/a|in_progress|Named UI tests,xcode-27,in_progress|$named" "401|build.yml|workflow_dispatch|ai/b|in_progress|Build,xcode-27,completed;Send the shards,ubuntu-latest,in_progress|$named"
check "a second between its build and its tests: the third waits" named "go=false" "2 of our jobs"
check "and so does a performance run" perf "go=false" "2 of our jobs"
setup "400|build.yml|workflow_dispatch|ai/a|in_progress|Pick a runner,ubuntu-latest,in_progress|$named" "401|build.yml|workflow_dispatch|ai/b|queued||$named"
check "two older ones about to start: the third waits" named "go=false" "about to start"
setup "600|build.yml|workflow_dispatch|ai/a|in_progress|Pick a runner,ubuntu-latest,in_progress|$named" "601|build.yml|workflow_dispatch|ai/b|queued||$named"
check "two newer ones do not hold it back" named "go=true" ""
setup "400|build.yml|workflow_dispatch|ai/a|in_progress|Named UI tests,mac-studio,in_progress|Named UI tests" "401|build.yml|workflow_dispatch|ai/b|in_progress||Named UI tests" "402|perf.yml|pull_request|ai/older|in_progress|Wait a minute for later pushes,ubuntu-latest,in_progress"
check "named runs on our Macs and a waiting performance run do not count" named "go=true" ""
setup "400|build.yml|push|v1.3.0-rc1|in_progress|Tests (1/4),mac-studio,in_progress"
check "a release run goes first" named "go=false" "the release run"

# The wait ends as soon as there is room.
setup "400|build.yml|schedule|main|in_progress|Tests (1/4),xcode-27,in_progress;Tests (2/4),xcode-27,in_progress"
( sleep 2; echo '{"jobs":[{"name":"Tests (1/4)","labels":["xcode-27"],"status":"completed"},{"name":"Tests (2/4)","labels":["xcode-27"],"status":"in_progress"}]}' > "$dir/jobs/400.json" ) &
check "goes once there is room, and says how long it waited" perf "go=true" "GitHub's Mac has room after 0 min of waiting" 60
wait

dir="$tmp/broken"; mkdir -p "$dir/jobs"; echo "not json" > "$dir/runs.json"
check "garbage from GitHub: goes on" perf "go=true" "no answer from GitHub"
rm -f "$dir/runs.json"
check "no answer at all: goes on" perf "go=true" "no answer from GitHub"

if (( fails )); then echo "$fails failed"; exit 1; fi
echo "all passed"
