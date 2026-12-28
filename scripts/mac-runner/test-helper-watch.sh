#!/usr/bin/env bash
# Tests for helper-watch.py, with the jobs API's answer from a file and a fixed clock. Runs in
# "Test the choice" and by hand: scripts/mac-runner/test-helper-watch.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=$(date -u -j -f %Y-%m-%dT%H:%M:%SZ 2026-12-28T12:00:00Z +%s 2>/dev/null || date -u -d 2026-12-28T12:00:00Z +%s)
fails=0
# job <file> <status> <conclusion> <created> <started> <ui conclusion> [name]
job() {
    local ui="" name="${7:-Tests (4/4) on a helper Mac}"
    [[ "$6" == none ]] || ui=",{\"name\":\"UI tests\",\"conclusion\":$6}"
    printf '{"jobs":[{"name":"Tests (3/4)","status":"completed","conclusion":"success","steps":[{"name":"UI tests","conclusion":"failure"}]},{"name":"%s","status":"%s","conclusion":%s,"created_at":"%s","started_at":%s,"runner_name":"helper-a1b2c3","steps":[{"name":"The simulator launches the app","conclusion":"success"}%s]}]}' \
        "$name" "$2" "$3" "$4" "$5" "$ui" > "$tmp/$1"
}
check() { # expected verdict, description, file, env...
    local want="$1" what="$2" file="$3"; shift 3
    local got
    got="$(env -i PATH="$PATH" SHARD=4 POLL=0 NOW="$now" JOBS_JSON="$tmp/$file" "$@" "$here/helper-watch.py" 2>/dev/null | sed -n 's/^verdict=//p')"
    if [[ "$got" == "$want" ]]; then echo "ok   $what"; else echo "FAIL $what: want '$want', got '$got'"; fails=$((fails + 1)); fi
}
job green.json    completed '"success"'   2026-12-28T11:00:00Z '"2026-12-28T11:01:00Z"' '"success"'
job red.json      completed '"failure"'   2026-12-28T11:00:00Z '"2026-12-28T11:01:00Z"' '"failure"'
job timeout.json  completed '"cancelled"' 2026-12-28T10:50:00Z '"2026-12-28T10:51:00Z"' '"cancelled"'
job lost.json     completed '"failure"'   2026-12-28T11:00:00Z '"2026-12-28T11:01:00Z"' none
job nosim.json    completed '"failure"'   2026-12-28T11:00:00Z '"2026-12-28T11:01:00Z"' '"skipped"'
job queued20.json queued    null          2026-12-28T11:40:00Z null '"skipped"'
job queued5.json  queued    null          2026-12-28T11:55:00Z null '"skipped"'
job long.json     in_progress null        2026-12-28T10:30:00Z '"2026-12-28T10:35:00Z"' null
job running.json  in_progress null        2026-12-28T11:20:00Z '"2026-12-28T11:30:00Z"' null
job other.json    completed '"success"'   2026-12-28T11:00:00Z '"2026-12-28T11:01:00Z"' '"success"' "Tests (2/4) on a helper Mac"
check green "UI tests green there: green"                   green.json
check red   "UI tests red there: red, it counts"            red.json
check again "cancelled at its limit: again on our Macs"     timeout.json
check again "runner lost before the UI tests: again"        lost.json
check again "simulator never launched the app: again"       nosim.json
check again "nobody took it in 15 minutes: again"           queued20.json
check ""    "queued 5 minutes: look again later"            queued5.json
check again "running past 70 minutes: again"                long.json
check ""    "running 30 minutes: look again later"          running.json
check ""    "another shard's helper job is not this one"    other.json
check again "no such job past the queue limit: again"       other.json QUEUE_LIMIT=-1
check ""    "the red test of shard 3 is not the helper's"   queued5.json
if (( fails )); then echo "$fails failed"; exit 1; fi
echo "all passed"
