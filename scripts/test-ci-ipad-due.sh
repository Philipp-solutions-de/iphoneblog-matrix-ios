#!/usr/bin/env bash
# Tests for ci-ipad-due.py, with the API's answers from files. Runs in ipad-nightly.yml before
# the decision, and by hand: scripts/test-ci-ipad-due.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
# want true|false, description, event, then runs as id:hours ago:commit:run conclusion:test job conclusion
# and, optional, :its test step's conclusion ("-" for a step that never ended; else as the job's)
check() {
    local want="$1" what="$2" event="$3"; shift 3
    rm -rf "$tmp/api"; mkdir "$tmp/api"
    python3 - "$tmp/api" "$@" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
now = datetime(2026, 12, 25, 11, 8, 38, tzinfo=timezone.utc)
runs = []
for spec in sys.argv[2:]:
    rid, hours, sha, run, job, *step = spec.split(":")
    step = (step[0] if step else job) or None
    step = None if step == "-" else step
    runs.append({"id": int(rid), "head_sha": sha, "conclusion": run or None, "html_url": "u/" + rid,
                 "created_at": (now - timedelta(hours=float(hours))).strftime("%Y-%m-%dT%H:%M:%SZ")})
    steps = [{"name": "Build the app and the UI test bundle", "conclusion": "success" if step else job or None},
             {"name": "UI tests on the iPad", "conclusion": step}]
    jobs = [{"name": "Is a run due?", "conclusion": "success"},
            {"name": "iPad tests", "conclusion": job or None, "steps": steps}]
    json.dump({"jobs": jobs}, open(f"{sys.argv[1]}/jobs-{rid}.json", "w"))
json.dump({"workflow_runs": runs}, open(f"{sys.argv[1]}/runs.json", "w"))
json.dump({"sha": "new"}, open(f"{sys.argv[1]}/head.json", "w"))
PY
    [[ "$what" != *"API error"* ]] || rm "$tmp/api/runs.json"
    local out
    out="$(env -i PATH="$PATH" GITHUB_RUN_ID=1 GITHUB_EVENT_NAME="$event" API_DIR="$tmp/api" \
        GITHUB_STEP_SUMMARY="$tmp/summary" NOW=1798196918 python3 "$here/ci-ipad-due.py" 2>"$tmp/err")"
    if [[ "$out" == "run=$want" ]] && { [[ $want == true ]] || grep -q '^::notice title=No iPad tests' "$tmp/err"; }; then
        echo "ok   $what"
    else
        echo "FAIL $what: want run=$want, got $out"; fails=$((fails + 1))
    fi
}
check true  "first run ever"                                schedule          1:0:new::
check true  "earlier slots that only skipped"               schedule          1:0:new:: 2:4:new:success:skipped 3:9:old:success:skipped
check true  "a skipped slot on the same commit is no pass"  schedule          1:0:new:: 2:30:new:success:skipped
check false "the tests ran five hours ago"                  schedule          1:0:new:: 2:1:old:success:skipped 3:5:old:success:success
check false "the tests failed five hours ago"               schedule          1:0:new:: 3:5:old:failure:failure
check false "the tests are running"                         schedule          1:0:new:: 3:1:old::
check true  "the tests ran 21 hours ago on another commit"  schedule          1:0:new:: 3:21:old:success:success
check false "this commit passed three days ago"             schedule          1:0:new:: 3:72:new:success:success
check true  "this commit failed three days ago"             schedule          1:0:new:: 3:72:new:failure:failure
check true  "broke off while building, two hours ago"     schedule          1:0:new:: 3:2:new:failure:failure:-
check true  "broke off, then two slots that skipped"     schedule          1:0:new:: 2:4:new:success:skipped 3:8:new:failure:failure:-
check false "built, then the tests failed"               schedule          1:0:new:: 3:2:old:failure:failure:failure
check true  "a cancelled run"                               schedule          1:0:new:: 3:2:old:cancelled:cancelled
check true  "a hand start"                                  workflow_dispatch 1:0:new:: 3:5:new:success:success
check true  "API error"                                     schedule          1:0:new:: 3:5:new:success:success
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
