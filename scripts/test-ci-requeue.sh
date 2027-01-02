#!/usr/bin/env bash
# Tests for ci-requeue.py, with the API's answers from files. Runs in requeue.yml before the
# decision, and by hand: scripts/test-ci-requeue.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/notes"
note() { printf '[{"message":"%s"}]' "$2" > "$tmp/notes/$1.json"; }
note 1 "The runner has received a shutdown signal. This can happen when the runner service is stopped, or a manually started runner is canceled."
note 2 "The self-hosted runner: mac-studio-2 lost communication with the server."
note 3 "Process completed with exit code 65."
echo '[]' > "$tmp/notes/4.json"
note 5 "The job was not acquired by Runner of type hosted even after multiple attempts"
note 6 "The run was canceled by @someone."
job() { printf '{"id":%s,"name":"%s","conclusion":"%s","runner_name":"%s"}' "$@"; }
jobs() { # file, jobs…
    local file="$1"; shift
    local items="" j
    for j in "$@"; do items="${items:+$items,}$j"; done
    printf '{"jobs":[%s]}' "$items" > "$tmp/$file"
}
jobs dropped.json "$(job 1 'Tests (2/4)' failure mac-studio)" "$(job 9 'Tests (1/4)' success mbp)"
jobs lost.json    "$(job 2 'Tests (3/4)' failure mac-studio-2)"
jobs mixed.json   "$(job 1 'Tests (2/4)' failure mac-studio)" "$(job 3 'Tests (1/4)' failure mbp)"
jobs own.json     "$(job 3 'Tests (1/4)' failure mbp)"
jobs silent.json  "$(job 4 'Build' failure mbp)"
jobs nomac.json   "$(job 9 'Wait a minute for later pushes' success hosted)" "$(job 5 'Performance tests' cancelled '')"
jobs nomac-own.json "$(job 5 'Tests (2/10)' cancelled '')" "$(job 3 'Tests (1/10)' failure hosted)"
jobs byhand.json  "$(job 6 'Performance tests' cancelled '')"
jobs twice.json   "$(job 1 'Tests (2/4)' failure mac-studio)" "$(job 2 'Tests (3/4)' failure mac-studio-2)"
jobs mbp.json     "$(job 1 'Tests (2/4)' failure mbp)"
jobs both.json    "$(job 1 'Tests (2/4)' failure mac-studio)" "$(job 2 'Tests (3/4)' failure mbp-2)"
jobs like.json    "$(job 1 'Tests (2/4)' failure mac-studio-old)"
jobs none.json    "$(job 9 'Tests (1/4)' success mbp)"
run() { printf '{"conclusion":"%s","run_attempt":%s,"run_number":10,"workflow_id":5,"head_branch":"main","event":"push"}' "$1" "$2" > "$tmp/run.json"; }
echo '{"workflow_runs":[{"run_number":10,"conclusion":"failure"},{"run_number":9,"conclusion":"success"}]}' > "$tmp/alone.json"
echo '{"workflow_runs":[{"run_number":11,"conclusion":null},{"run_number":10,"conclusion":"failure"}]}' > "$tmp/later.json"
echo '{"workflow_runs":[{"run_number":11,"conclusion":"cancelled"},{"run_number":10,"conclusion":"failure"}]}' > "$tmp/later-cancelled.json"
fails=0
check() { # want, description, conclusion, attempt, jobs file[, runs file]
    local out
    run "$3" "$4"
    out="$(env -i PATH="$PATH" GITHUB_REPOSITORY=o/r NO_RERUN=1 RUN_JSON="$tmp/run.json" \
        JOBS_JSON="$tmp/$5" RUNS_JSON="$tmp/${6:-alone.json}" ANNOTATIONS_DIR="$tmp/notes" python3 "$here/ci-requeue.py" 7 2>/dev/null)"
    if grep -qx "requeue=$1" <<<"$out"; then
        echo "ok   $2"
    else
        echo "FAIL $2: want $1, got $out"; fails=$((fails + 1))
    fi
}
check yes "a shard the Studio dropped"         failure 1 dropped.json
check yes "a runner that lost the server"      failure 1 lost.json
check yes "dropped again on the rerun"         failure 2 dropped.json
check yes "somebody at the Studio a third time" failure 3 dropped.json
check yes "and a tenth time, on two instances" failure 10 twice.json
check no  "but not without end"                failure 20 dropped.json
check no  "a real red test on a late attempt"  failure 5 mixed.json
check yes "a job the MacBook Pro dropped"      failure 2 mbp.json
check no  "the MacBook Pro a third time"       failure 3 mbp.json
check no  "a third time, not only the Studio"  failure 3 both.json
check no  "a name that only starts like it"    failure 3 like.json
check no  "a dropped and a real red test"      failure 1 mixed.json
check no  "a real red test"                    failure 1 own.json
check no  "a failure without annotation"       failure 1 silent.json
check yes "a job that never got a Mac"         failure 1 nomac.json
check yes "no Mac again on the rerun"          failure 2 nomac.json
check no  "no Mac a third time"                failure 3 nomac.json
check no  "no Mac, and a real red test"        failure 1 nomac-own.json
check no  "a job cancelled by hand"            failure 1 byhand.json
check no  "no failed job"                      failure 1 none.json
check no  "a cancelled run"                    cancelled 1 dropped.json
check no  "a green run"                        success 1 dropped.json
check no  "a later run on the branch"          failure 1 dropped.json later.json
check yes "the later run was cancelled"        failure 1 dropped.json later-cancelled.json
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
