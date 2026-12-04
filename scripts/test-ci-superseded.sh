#!/usr/bin/env bash
# Tests for ci-superseded.py, with the API's answers from files. Runs in the job "Pick a
# runner" before the pick, and by hand: scripts/test-ci-superseded.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
echo '{"run_number":10,"workflow_id":7,"created_at":"2026-12-03T10:00:00Z"}' > "$tmp/run.json"
run() { # run_number:status:conclusion:branch:event
    local n s c b e
    IFS=: read -r n s c b e <<<"$1"
    printf '{"run_number":%s,"status":"%s","conclusion":%s,"head_branch":"%s","event":"%s","head_sha":"abcdef0123"}' \
        "$n" "$s" "$( [[ -n "$c" ]] && echo "\"$c\"" || echo null)" "$b" "$e"
}
runs() { # file, runs…
    local file="$1"; shift
    local items="" r
    for r in "$@"; do items="${items:+$items,}$(run "$r")"; done
    printf '{"workflow_runs":[%s]}' "$items" > "$tmp/$file"
}
runs alone.json      10:in_progress::main:push
runs later.json      10:in_progress::main:push 11:pending::main:push
runs earlier.json    10:in_progress::main:push 9:completed:success:main:push
runs cancelled.json  10:in_progress::main:push 11:completed:cancelled:main:push
runs other.json      10:in_progress::main:push 11:queued::main:workflow_dispatch 12:queued::topic:push
runs pr-later.json   10:queued::topic:pull_request 11:queued::topic:pull_request
echo '{"state":"open","merged_at":null}' > "$tmp/open.json"
echo '{"state":"closed","merged_at":"2026-12-03T10:05:00Z"}' > "$tmp/merged.json"
echo '{"state":"closed","merged_at":null}' > "$tmp/closed.json"
fails=0
check() { # want yes|no, description, mode, env…
    local want="$1" what="$2" mode="$3"; shift 3
    local out
    out="$(env -i PATH="$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=1 NO_CANCEL=1 NOW=1764756000 \
        RUN_JSON="$tmp/run.json" "$@" python3 "$here/ci-superseded.py" "$mode" 2>/dev/null)"
    if grep -qx "superseded=$want" <<<"$out"; then
        echo "ok   $what"
    else
        echo "FAIL $what: want $want, got $(tr '\n' ' ' <<<"$out")"; fails=$((fails + 1))
    fi
}
main=(GITHUB_EVENT_NAME=push GITHUB_REF_NAME=main)
pr=(GITHUB_EVENT_NAME=pull_request GITHUB_HEAD_REF=topic GITHUB_REF_NAME=5/merge PR_NUMBER=5)
check no  "main, alone"                        wait   "${main[@]}" RUNS_JSON="$tmp/alone.json"
check yes "main, a later push waits"           wait   "${main[@]}" RUNS_JSON="$tmp/later.json"
check yes "main, Build on the Mac, later push" check  "${main[@]}" RUNS_JSON="$tmp/later.json"
check no  "main, only an earlier run"          check  "${main[@]}" RUNS_JSON="$tmp/earlier.json"
check no  "main, the later run was cancelled"  check  "${main[@]}" RUNS_JSON="$tmp/cancelled.json"
check no  "other events and branches"          check  "${main[@]}" RUNS_JSON="$tmp/other.json"
check no  "shard on main, later push"          closed "${main[@]}" RUNS_JSON="$tmp/later.json"
check no  "weekly schedule"                    check  GITHUB_EVENT_NAME=schedule GITHUB_REF_NAME=main RUNS_JSON="$tmp/later.json"
check no  "pull request open, alone"           check  "${pr[@]}" PR_JSON="$tmp/open.json" RUNS_JSON="$tmp/alone.json"
check yes "pull request open, later push"      check  "${pr[@]}" PR_JSON="$tmp/open.json" RUNS_JSON="$tmp/pr-later.json"
check yes "pull request merged"                check  "${pr[@]}" PR_JSON="$tmp/merged.json" RUNS_JSON="$tmp/alone.json"
check yes "pull request closed, shard"         closed "${pr[@]}" PR_JSON="$tmp/closed.json"
check no  "pull request open, shard"           closed "${pr[@]}" PR_JSON="$tmp/open.json"
check no  "API error: the run goes on"         check  "${main[@]}" RUNS_JSON="$tmp/missing.json"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
