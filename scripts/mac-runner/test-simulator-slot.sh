#!/usr/bin/env bash
# Tests for simulator-slot.sh: one holder at a time, a build job skips the slot, the next job
# gets it when the holder gives it back or dies, only the holder can give it back, and a Mac
# with two slots lets two jobs hold one each; with the shared directory (the Mac Studio) CI takes
# only its own slot and sessions only theirs, the third session waits, and a killed session's
# slot is free again; each session slot has its own simulator (#431).
#   scripts/mac-runner/test-simulator-slot.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null; rm -rf "$tmp"' EXIT
export SIMULATOR_SLOT="$tmp/slot" SIMULATOR_SLOT_NO_SHUTDOWN=1 GITHUB_JOB=test
export SIMULATOR_SLOT_SHARED="$tmp/shared"   # none yet: own slots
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

# Two slots (the Mac Studio): two jobs hold one each, the third waits.
export SIMULATOR_SLOTS=2
worker; d=$!; worker; e=$!; worker; f=$!
slot "$d" take >/dev/null; slot "$e" take >/dev/null
check "two slots: two jobs hold one each" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$d" && "$(cat "$SIMULATOR_SLOT-2/pid")" == "$e" ]]'
slot "$f" take > "$tmp/f.log" & waiter=$!
sleep 7
check "two slots: the third job waits" 'kill -0 "$waiter" 2>/dev/null'
slot "$e" give >/dev/null
wait "$waiter"
check "two slots: the third gets the slot given back" '[[ "$(cat "$SIMULATOR_SLOT-2/pid")" == "$f" && "$(cat "$SIMULATOR_SLOT/pid")" == "$d" ]]'
slot "$d" give >/dev/null; slot "$f" give >/dev/null
check "two slots: both free again" '[[ ! -e "$SIMULATOR_SLOT" && ! -e "$SIMULATOR_SLOT-2" ]]'
unset SIMULATOR_SLOTS

# Shared slots: 1 for CI, 2 and 3 for local sessions.
"$here/simulator-slot.sh" init "ci 1" "session 2 3" >/dev/null
sh="$SIMULATOR_SLOT_SHARED"
check "init: a sticky directory everyone can write" '[[ "$(stat -c %a "$sh" 2>/dev/null || stat -f %Mp%Lp "$sh")" == 1777 ]]'
session() { SIMULATOR_SLOT_CLASS=session SLOT_WORKER_PID="$1" "$here/simulator-slot.sh" "${@:2}"; }
worker; s1=$!; worker; s2=$!; worker; s3=$!; worker; c1=$!; worker; c2=$!
session "$s1" take >/dev/null; session "$s2" take >/dev/null
check "shared: two sessions take slots 2 and 3" '[[ "$(cat "$sh/2/pid")" == "$s1" && "$(cat "$sh/3/pid")" == "$s2" && ! -e "$sh/1" ]]'
# One simulator per session slot (#431): each holder learns its slot's number, names its
# simulator after it and records it in its own slot only.
check "held: each session knows its own slot" '[[ "$(session "$s1" held)" == 2 && "$(session "$s2" held)" == 3 && -z "$(session "$s3" held)" ]]'
session "$s1" device UDID-SLOT-2; session "$s2" device UDID-SLOT-3; session "$s3" device UDID-NOBODY
check "device: each slot records its own holder's simulator" '[[ "$(cat "$sh/2/device")" == UDID-SLOT-2 && "$(cat "$sh/3/device")" == UDID-SLOT-3 ]]'
# build.sh's way (scripts/session-slot.sh): take the slot with no simulator yet, then name it
# after the slot. Two runs at once get two slots and two names.
session "$s1" give >/dev/null; session "$s2" give >/dev/null
names="$(for i in 1 2; do bash -c '
    cd "$1" && . scripts/session-slot.sh
    session_slot_take "" "test $2" 2>/dev/null
    session_slot_device "UDID-RUN-$2"
    echo "$SESSION_SLOT_NUMBER $(cat "$3/$SESSION_SLOT_NUMBER/device")"
    sleep 3' run "$here/../.." "$i" "$sh" 2>/dev/null & done; wait)"
check "two runs: one slot and one simulator each" '[[ "$(sort <<<"$names" | paste -sd , -)" == "2 UDID-RUN-1,3 UDID-RUN-2" || "$(sort <<<"$names" | paste -sd , -)" == "2 UDID-RUN-2,3 UDID-RUN-1" ]]'
check "two runs: both slots given back on exit" '[[ ! -e "$sh/2" && ! -e "$sh/3" ]]'
session "$s1" take >/dev/null; session "$s2" take >/dev/null
session "$s3" take 2> "$tmp/s3.err" > /dev/null & waiter=$!
sleep 7
check "shared: the third session waits, CI's slot stays free" 'kill -0 "$waiter" 2>/dev/null && [[ ! -e "$sh/1" ]]'
check "shared: the waiting session says so in one line" '[[ "$(grep -c waiting "$tmp/s3.err")" == 1 ]]'
slot "$c1" take >/dev/null
check "shared: CI takes slot 1 while the sessions hold theirs" '[[ "$(cat "$sh/1/pid")" == "$c1" ]]'
slot "$c2" take > /dev/null & cwaiter=$!
sleep 6
check "shared: a second CI job waits for slot 1, never a session slot" 'kill -0 "$cwaiter" 2>/dev/null && [[ "$(cat "$sh/2/pid")" == "$s1" && "$(cat "$sh/3/pid")" == "$s2" ]]'
kill "$s1"; wait "$s1" 2>/dev/null
wait "$waiter"
check "shared: a killed session's slot goes to the waiting one" '[[ "$(cat "$sh/2/pid")" == "$s3" ]]'
session "$s2" give >/dev/null
check "shared: a session gives its slot back" '[[ ! -e "$sh/3" ]]'
slot "$c1" give >/dev/null
wait "$cwaiter"
check "shared: the waiting CI job gets slot 1" '[[ "$(cat "$sh/1/pid")" == "$c2" && ! -e "$sh/3" ]]'
session "$s3" give >/dev/null; slot "$c2" give >/dev/null
check "shared: all free again" '[[ -z "$(ls "$sh" | grep -v slots)" ]]'

(( fails == 0 )) && echo "all simulator-slot tests passed" || { echo "$fails failed"; exit 1; }
