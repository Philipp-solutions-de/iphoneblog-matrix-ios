#!/usr/bin/env bash
# Tests for helper-run.py's verdict, with the API's answers from files. Runs in "Test the choice"
# and by hand: scripts/mac-runner/test-helper-run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
runs() { printf '{"workflow_runs":[{"id":1,"display_title":"Helper Mac: unit tests for run %s","status":"%s"}]}' "$1" "$2" > "$tmp/runs.json"; }
step() { printf '{"jobs":[{"steps":[{"name":"The simulator launches the app","status":"completed","conclusion":"success"}%s]}]}' "$1" > "$tmp/jobs.json"; }
check() { # expected verdict, description, env...
    local want="$1" what="$2" got; shift 2
    if got="$(env -i PATH="$PATH" GITHUB_RUN_ID=77 RUNS_JSON="$tmp/runs.json" JOBS_JSON="$tmp/jobs.json" "$@" "$here/helper-run.py" verdict 2>/dev/null)" && [[ "$got" == "$want" ]]; then
        echo "ok   $what"
    else echo "FAIL $what: want '$want', got '$got'"; fails=$((fails + 1)); fi
}
runs 77 completed
step ',{"name":"Unit tests","status":"completed","conclusion":"success"}'
check green "green there: not run again"
step ',{"name":"Unit tests","status":"completed","conclusion":"failure"}'
check "" "red there: they run here"
step ',{"name":"Unit tests","status":"completed","conclusion":"cancelled"}'
check "" "cancelled at its limit: they run here"
step ',{"name":"Unit tests","status":"completed","conclusion":"skipped"}'
check "" "its simulator never launched the app: they run here"
runs 77 in_progress
step ',{"name":"Unit tests","status":"in_progress","conclusion":null}'
check "" "still running: no waiting, they run here"
step ',{"name":"Unit tests","status":"completed","conclusion":"success"}'
check green "green, its last steps still running"
runs 77 queued
echo '{"jobs":[]}' > "$tmp/jobs.json"
check "" "never taken: they run here"
runs 777 completed
step ',{"name":"Unit tests","status":"completed","conclusion":"success"}'
check "" "only another run's is green: they run here"
echo 'no JSON' > "$tmp/runs.json"
check "" "no usable answer: they run here"
# The title verdict looks for is the one helper.yml gives its run.
if grep -qxF 'run-name: "Helper Mac: unit tests for run ${{ inputs.run }}"' "$here/../../.github/workflows/helper.yml"; then
    echo "ok   helper.yml's run-name"
else echo "FAIL helper.yml's run-name is not the title helper-run.py looks for"; fails=$((fails + 1)); fi
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
