#!/usr/bin/env bash
# Tests for simulator-slot.sh: one holder at a time, a build job skips the slot, the next job
# gets it when the holder gives it back or dies, and only the holder can give it back.
#   scripts/mac-runner/test-simulator-slot.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null; rm -rf "$tmp"' EXIT
export SIMULATOR_SLOT="$tmp/slot" SIMULATOR_SLOT_NO_SHUTDOWN=1 GITHUB_JOB=test
fails=0
check() { # name, condition
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}
# A stand-in for a job's Runner.Worker: a process that lives until it is killed.
worker() { sleep 600 >/dev/null 2>&1 & pids+=($!); }
slot() { SLOT_WORKER_PID="$1" "$here/simulator-slot.sh" "$2"; }

worker; a=$!; worker; b=$!; worker; c=$!
slot "$a" take >/dev/null
check "the first job takes the free slot" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$a" ]]'

out="$(GITHUB_JOB=build slot "$b" take)"
check "a build job does not wait" '[[ "$out" == *"not needed"* && "$(cat "$SIMULATOR_SLOT/pid")" == "$a" ]]'

slot "$a" take >/dev/null
check "the holder taking it again keeps it" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$a" ]]'

slot "$b" take > "$tmp/b.log" & waiter=$!
sleep 7
check "the second job waits while the first holds it" 'kill -0 "$waiter" 2>/dev/null && [[ "$(cat "$SIMULATOR_SLOT/pid")" == "$a" ]]'

slot "$c" give >/dev/null
check "a job that does not hold it cannot give it back" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$a" ]]'

slot "$a" give >/dev/null
wait "$waiter"
check "the waiting job gets it once the holder gives it back" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$b" ]]'

kill "$b"; wait "$b" 2>/dev/null
slot "$c" take > "$tmp/c.log"
check "a dead holder's slot is taken over" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$c" ]] && grep -q "is gone" "$tmp/c.log"'

slot "$c" give >/dev/null
check "given back, the slot is free" '[[ ! -e "$SIMULATOR_SLOT" ]]'

(( fails == 0 )) && echo "all simulator-slot tests passed" || { echo "$fails failed"; exit 1; }
