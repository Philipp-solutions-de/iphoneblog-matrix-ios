#!/usr/bin/env bash
# Tests for simulator-slot.sh: one holder at a time, a build job skips the slot, the next job
# gets it when the holder gives it back or dies, only the holder can give it back, and a Mac
# with two slots lets two jobs hold one each; with the shared directory (the Mac Studio) CI takes
# only its own slot and sessions only theirs, the third session waits, and a killed session's
# slot is free again; each session slot has its own simulator (#431). The shared blocks (#406):
# scripts/simulator.sh picks and names the run's simulator, xcodebuild-common.sh's pass_to_tests,
# and scripts/homeserver.sh's profiles, all without a real simulator or Synapse.
#   scripts/mac-runner/test-simulator-slot.sh
set -uo pipefail
# GitHub sets CI=true on every runner, and session_slot_take takes no slot in CI: the checks of
# a session's slot then all failed there and passed on a Mac (2026-12-26 to 28). The one check of
# the CI case sets CI=true itself.
unset CI
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null; rm -rf "$tmp"' EXIT
export SIMULATOR_SLOT="$tmp/slot" SIMULATOR_SLOT_NO_SHUTDOWN=1 GITHUB_JOB=test
export SIMULATOR_SLOT_SHARED="$tmp/shared"   # none yet: own slots
fails=0
check() { # name, condition
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); return 1; fi
}
# A stand-in for a job's Runner.Worker: a process that lives until it is killed.
worker() { sleep 600 >/dev/null 2>&1 & pids+=($!); }
slot() { SLOT_WORKER_PID="$1" "$here/simulator-slot.sh" "$2"; }

worker; a=$!; worker; b=$!; worker; c=$!
slot "$a" take >/dev/null
check "the first job takes the free slot" '[[ "$(cat "$SIMULATOR_SLOT/pid")" == "$a" ]]'

# **Every job that boots a simulator takes a slot** (2026-12-29: the fallback of a helper's shard,
# job test-helper-again, ran beside another shard on a Mac with one slot). A job with the test
# shard's steps or a launch check of its own boots one.
booting="$(python3 - "$here/../../.github/workflows" <<'PY'
import pathlib, re, sys, yaml
class L(yaml.SafeLoader): pass
for f in sorted(pathlib.Path(sys.argv[1]).glob("*.yml")):
    text = f.read_text()
    for name, job in (yaml.load(text, L).get("jobs") or {}).items():
        steps = " ".join(str(s.get("run", "")) for s in job.get("steps") or [] if isinstance(s, dict))
        if re.search(r"build\.sh (launch-check|ui|test)\b|perf\.sh", steps):
            print(name)
PY
)"
slot_jobs="$(sed -n 's/^SLOT_JOBS="\(.*\)"$/\1/p' "$here/simulator-slot.sh")"
for j in $booting; do
    check "job $j boots a simulator and is in SLOT_JOBS" '[[ " $slot_jobs " == *" $j "* ]]'
done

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
# `wait` with the two pids: on Ubuntu 26.04 a bare one in here never came back, it repeated
# "wait: pid … is not a child of this shell" until the job's limit.
names="$(runs=(); for i in 1 2; do bash -c '
    cd "$1" && . scripts/session-slot.sh
    session_slot_take "" "test $2"
    session_slot_device "UDID-RUN-$2"
    echo "$SESSION_SLOT_NUMBER $(cat "$3/$SESSION_SLOT_NUMBER/device")"
    sleep 3' run "$here/../.." "$i" "$sh" 2>>"$tmp/two-runs.err" & runs+=($!); done; wait "${runs[@]}")"
check "two runs: one slot and one simulator each" '[[ "$(sort <<<"$names" | paste -sd , -)" == "2 UDID-RUN-1,3 UDID-RUN-2" || "$(sort <<<"$names" | paste -sd , -)" == "2 UDID-RUN-2,3 UDID-RUN-1" ]]' \
    || { echo "     got: $(paste -sd , - <<<"$names")"; sed 's/^/     run: /' "$tmp/two-runs.err"; }
check "two runs: both slots given back on exit" '[[ ! -e "$sh/2" && ! -e "$sh/3" ]]'
# One slot, one holder, also where mkdir says yes although the directory is there: Ubuntu 26.04's
# does when two make it in the same moment. This one always does.
mkdir "$tmp/yes"
printf '#!/bin/sh\n/bin/mkdir "$@" 2>/dev/null\nexit 0\n' > "$tmp/yes/mkdir"; chmod 755 "$tmp/yes/mkdir"
PATH="$tmp/yes:$PATH" session "$s1" take >/dev/null; PATH="$tmp/yes:$PATH" session "$s2" take >/dev/null
check "a mkdir that says yes to both: still a slot each" '[[ "$(cat "$sh/2/pid")" == "$s1" && "$(cat "$sh/3/pid")" == "$s2" ]]' \
    || echo "     slot 2: $(cat "$sh/2/pid" 2>&1), slot 3: $(cat "$sh/3/pid" 2>&1); takers $s1 $s2"
session "$s1" give >/dev/null; session "$s2" give >/dev/null
# A holder that died, and two takers while its simulator shuts down (here 2 s): the second must not
# clear away the slot the first has just taken.
mkdir "$tmp/slow"
printf '#!/bin/sh\nsleep 2\n' > "$tmp/slow/xcrun"; chmod 755 "$tmp/slow/xcrun"
sleep 600 >/dev/null 2>&1 & dead=$!
SLOT_DEVICE=UDID-DEAD session "$dead" take >/dev/null
kill "$dead"; wait "$dead" 2>/dev/null
( unset SIMULATOR_SLOT_NO_SHUTDOWN; PATH="$tmp/slow:$PATH"; session "$s1" take ) > "$tmp/first.log" & first=$!
sleep 1
( unset SIMULATOR_SLOT_NO_SHUTDOWN; PATH="$tmp/slow:$PATH"; session "$s2" take ) > "$tmp/second.log" & second=$!
wait "$first" "$second"
check "a dead holder and two takers: a slot each" '[[ "$(cat "$sh/2/pid")" == "$s1" && "$(cat "$sh/3/pid")" == "$s2" ]]' \
    || { echo "     takers $s1 $s2"; sed 's/^/     first: /' "$tmp/first.log"; sed 's/^/     second: /' "$tmp/second.log"; }
session "$s1" give >/dev/null; session "$s2" give >/dev/null
check "both slots given back" '[[ ! -e "$sh/2" && ! -e "$sh/3" ]]'
# A live holder stays the holder for everyone who looks, at any time and in any language: one that
# looked gone lost its slot, and two runs then shared a simulator.
session "$s1" take >/dev/null
lost=0
for i in $(seq 1 40); do
    l=C; (( i % 2 )) || l=de_DE.UTF-8
    [[ "$(LC_ALL=$l "$here/simulator-slot.sh" status 2>/dev/null)" == *"2 held by $s1 "* ]] || lost=$((lost + 1))
    sleep 0.05
done
check "a live holder never looks gone (40 looks, two languages)" '(( lost == 0 ))' || echo "     looked gone $lost times"
echo "note: ps gave $(for i in $(seq 1 100); do LC_ALL=C ps -o lstart= -p "$s1"; sleep 0.02; done | sort -u | wc -l | tr -d ' ') different start time(s) for one process in 100 calls"
session "$s1" give >/dev/null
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

# ---- The shared blocks (#406) ----
repo="$here/../.."
# simulator_pick against a fake xcrun: two iOS 27.2 runtimes (the general one and the Duo's
# device-specific one), an older 26.0 that already has "perf-iphone-17-pro", and `simctl create`
# recorded instead of run.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/xcrun" <<'FAKE'
#!/usr/bin/env bash
if [[ "$2" == list ]]; then cat <<'JSON'
{"runtimes": [
  {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4", "version": "27.2", "platform": "iOS", "isAvailable": true, "name": "iOS 27.2"},
  {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "version": "27.2", "platform": "iOS", "isAvailable": true, "name": "iOS 27.2"},
  {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-0", "version": "26.0", "platform": "iOS", "isAvailable": true, "name": "iOS 26.0"},
  {"identifier": "com.apple.CoreSimulator.SimRuntime.watchOS-12-0", "version": "12.0", "platform": "watchOS", "isAvailable": true, "name": "watchOS 12.0"}],
 "devicetypes": [{"name": "iPhone 17 Pro", "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"}],
 "devices": {
  "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
    {"name": "Thorsten iPhone 17 Pro", "udid": "UDID-272-OWNER", "isAvailable": true, "state": "Booted"},
    {"name": "slotB iPhone 17 Pro Max", "udid": "UDID-272-OWNER-MAX", "isAvailable": true, "state": "Shutdown"},
    {"name": "iPhone 17 Pro (slot 2)", "udid": "UDID-272-SLOT2", "isAvailable": true}],
  "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
    {"name": "iPhone 17 Pro (slot 3)", "udid": "UDID-260-SLOT3", "isAvailable": true},
    {"name": "perf-iphone-17-pro", "udid": "UDID-260-PERF", "isAvailable": true}]}}
JSON
elif [[ "$2" == create ]]; then echo "$3|$4|$5" >> "$FAKE_LOG"; echo "UDID-NEW"
fi
FAKE
chmod +x "$tmp/bin/xcrun"
pick() { PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/creates" bash -c '. "$1/scripts/simulator.sh"; simulator_pick "${@:2}"' pick "$repo" "$@" 2>/dev/null; }
rm -f "$tmp/creates"
check "pick: the slot's simulator on the newest general runtime" '[[ "$(pick "iPhone 17 Pro (slot 2)" "iPhone 17 Pro")" == "com.apple.CoreSimulator.SimRuntime.iOS-27-2 UDID-272-SLOT2" ]]'
check "pick: one on an older runtime does not count; made on the newest" '[[ "$(pick "iPhone 17 Pro (slot 3)" "iPhone 17 Pro")" == *" UDID-NEW" && "$(cat "$tmp/creates")" == "iPhone 17 Pro (slot 3)|com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro|com.apple.CoreSimulator.SimRuntime.iOS-27-2" ]]'
rm -f "$tmp/creates"
check "pick anywhere: perf's own simulator on any runtime, nothing made" '[[ "$(pick perf-iphone-17-pro "iPhone 17 Pro" anywhere)" == *" UDID-260-PERF" && ! -e "$tmp/creates" ]]'
check "pick: an unknown type fails and makes nothing" '! pick "iPhone 99 (slot 2)" "iPhone 99" >/dev/null && [[ ! -e "$tmp/creates" ]]'

# simulator_is_own: build.sh test resets only a slot's simulator, and in a slot only that one's.
own() { PATH="$tmp/bin:$PATH" bash -c 'SESSION_SLOT_NUMBER="$2"; . "$1/scripts/simulator.sh"; simulator_is_own "$3"' own "$repo" "$@" 2>&1; }
check "own: the held slot's simulator, and without a slot any slot's" 'own 2 UDID-272-SLOT2 && own "" UDID-260-SLOT3'
check "own: not another slot's, not one of another name, not an unknown one" '! own 3 UDID-272-SLOT2 >/dev/null && [[ "$(own 2 UDID-260-PERF)" == *"perf-iphone-17-pro"*"not this run"* ]] && ! own "" UDID-260-PERF >/dev/null && ! own "" NONE >/dev/null'

# The owner's two simulators: refused by udid and by name, before a slot is taken; any other passes.
not_private() { PATH="$tmp/bin:$PATH" bash -c '. "$1/scripts/simulator.sh"; simulator_not_private "$2"' np "$repo" "$1" 2>/dev/null; }
for d in UDID-272-OWNER udid-272-owner UDID-272-OWNER-MAX "Thorsten iPhone 17 Pro" "slotB iPhone 17 Pro Max" booted; do
    check "private: $d is refused" '! not_private "$d"'
done
check "private: any other named one passes" 'not_private UDID-260-PERF && not_private "slotB iPad Pro 11" && not_private "iPhone 17 Pro (slot 2)"'
for a in test ui integration launch-check; do for v in DEVICE=UDID-272-OWNER "DEVICE_NAME=slotB iPhone 17 Pro Max"; do
    out="$(env PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/creates" "$v" bash "$repo/scripts/build.sh" "$a" 2>&1)"; status=$?
    check "build.sh $a with $v stops before it takes a slot" '[[ "$status" == 1 && "$out" == *"owner'"'"'s own"* && "$out" != *"simulator slot:"* ]]'
done; done

# simulator_take: the slot first, then the name (simulator_pick stubbed: it echoes the name).
take_run() { # what, type, udid, name, fallback, [anywhere] → "slot|name|device|recorded device"
    bash -c '
    cd "$1" && . scripts/session-slot.sh && . scripts/simulator.sh
    simulator_pick() { echo "RT UDID[$1|${3:-}]"; }
    simulator_take "${@:3}" 2>/dev/null
    echo "$SESSION_SLOT_NUMBER|$sim_name|$sim_device|$(cat "$2/$SESSION_SLOT_NUMBER/device" 2>/dev/null)"
    sleep "${TAKE_HOLD:-0}"' take "$repo" "$sh" "$@"
}
out="$(take_run "test" "iPhone 17 Pro" "" "" "iPhone 17 Pro")"
check "take: a slot's run gets '<type> (slot N)' and records it" '[[ "$out" == "2|iPhone 17 Pro (slot 2)|UDID[iPhone 17 Pro (slot 2)|]|UDID[iPhone 17 Pro (slot 2)|]" ]]'
check "take: the slot is given back when the run ends" '[[ ! -e "$sh/2" ]]'
out="$(take_run "test" "iPhone 17 Pro" "" "Runner Sim" "iPhone 17 Pro")"
check "take: a given name (DEVICE_NAME) wins over the slot's" '[[ "$out" == "2|Runner Sim|UDID[Runner Sim|]|UDID[Runner Sim|]" ]]'
out="$(take_run "test" "iPhone 17 Pro" "GIVEN-UDID" "" "iPhone 17 Pro")"
check "take: a given udid (DEVICE) is used as it is, nothing picked" '[[ "$out" == "2||GIVEN-UDID|GIVEN-UDID" ]]'
out="$(CI=true take_run "perf" "iPhone 17 Pro" "" "" "perf-iphone-17-pro" anywhere)"
check "take without a slot (CI): the fallback name, anywhere" '[[ "$out" == "|perf-iphone-17-pro|UDID[perf-iphone-17-pro|anywhere]|" ]]'
out="$(take_run "store" "iPhone 17 Pro Max" "" "" "iPhone 17 Pro Max" anywhere)"
check "take in a slot: never anywhere, the slot's own on the newest runtime" '[[ "$out" == "2|iPhone 17 Pro Max (slot 2)|UDID[iPhone 17 Pro Max (slot 2)|]|"* ]]'
# Two runs at once (build.sh and perf.sh, say): two slots, two simulators.
names="$(TAKE_HOLD=3 take_run "ui" "iPhone 17 Pro" "" "" "iPhone 17 Pro" & u=$!; TAKE_HOLD=3 take_run "perf" "iPhone 17 Pro" "" "" "perf-iphone-17-pro" anywhere & wait "$u" $!)"
check "take: two runs at once, two slots and two simulators" '[[ "$(cut -d"|" -f1,2 <<<"$names" | sort | paste -sd , -)" == "2|iPhone 17 Pro (slot 2),3|iPhone 17 Pro (slot 3)" ]]'
check "take: both slots given back" '[[ ! -e "$sh/2" && ! -e "$sh/3" ]]'

# The keyboard tip: off on the simulator named, for build.sh and perf.sh from one place; perf.sh
# turns it off once the boot has ended, never on a simulator PERF_DEVICE names.
mkdir -p "$tmp/tip/scripts"   # with a bundle-id.sh of its own: CI checks out scripts/ only, no brand/
printf '#!/bin/sh\necho test.app\n' > "$tmp/tip/scripts/bundle-id.sh"; chmod +x "$tmp/tip/scripts/bundle-id.sh"
printf '#!/bin/sh\necho "$*" >> "$TIP_LOG"\n' > "$tmp/tip/xcrun"; chmod +x "$tmp/tip/xcrun"
tip() { # shell code run after simulator.sh → the simctl calls, one per line
    rm -f "$tmp/tip/log"; : > "$tmp/tip/log"
    PATH="$tmp/tip:$PATH" TIP_LOG="$tmp/tip/log" bash -c 'set -euo pipefail; . "$1/scripts/simulator.sh"; cd "$2"; eval "$3"' tip "$repo" "$tmp/tip" "$1" >/dev/null 2>&1 || echo "failed"
    cat "$tmp/tip/log"
}
tip_writes="simctl spawn U1 defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true
simctl spawn U1 defaults write com.apple.Preferences KeyboardContinuousPathEnabled -bool false"
check "keyboard tip: both settings, on the simulator named" '[[ "$(tip "keyboard_tip_off U1")" == "$tip_writes" ]]'
clean="$(sed -n '/^clean_simulator() {/,/^}/p' "$repo/scripts/perf.sh")"
out="$(tip "$clean"$'\n''device=U1; clean_simulator')"
check "perf.sh: waits for the boot first, the tip off last" '[[ "$(head -1 <<<"$out")" == "simctl bootstatus U1 -b" && "$(tail -2 <<<"$out")" == "$tip_writes" && "$out" == *"simctl keychain U1 reset"* ]]'
out="$(tip "$clean"$'\n''device=U1 PERF_DEVICE=U1; clean_simulator')"
check "perf.sh with PERF_DEVICE: no setting and no keychain touched" '[[ "$out" == "simctl bootstatus U1 -b"* && "$out" != *failed* && "$out" != *keychain* && "$out" != *defaults* ]]'
check "perf.sh: never on a real phone" '[[ "$(grep -c "clean_simulator; fi" "$repo/scripts/perf.sh")" == 1 ]] && grep -q "if \[\[ -z \"\$lan\" \]\]; then clean_simulator; fi" "$repo/scripts/perf.sh"'
check "build.sh: each place that prepares a simulator names it" '[[ "$(grep -c "keyboard_tip_off \"\$device\"" "$repo/scripts/build.sh")" == 3 && "$(grep -c "^keyboard_tip_off()" "$repo/scripts/build.sh")" == 0 ]]'

# pass_to_tests: only what is set, under TEST_RUNNER_.
out="$(IPHONEBLOG_TEST_USER=tester IPHONEBLOG_TEST_ROOM2= bash -c '. "$1/scripts/xcodebuild-common.sh"
    pass_to_tests TEST_USER TEST_ROOM2 ONE_ALIAS; env | grep "^TEST_RUNNER_" | sort | paste -sd , -' x "$repo")"
check "pass_to_tests: a set variable passes, an empty or unset one does not" '[[ "$out" == "TEST_RUNNER_IPHONEBLOG_TEST_USER=tester" ]]'
out="$(SPM_DIR=/tmp/spm bash -c '. "$1/scripts/xcodebuild-common.sh"; echo "${xcodebuild_common[*]} ${simulator_signing[*]}"' x "$repo")"
check "xcodebuild-common: SPM_DIR and the simulator signing" '[[ "$out" == *"-clonedSourcePackagesDirPath /tmp/spm"* && "$out" == *"CODE_SIGN_IDENTITY=-"* && "$out" == *"ARCHS=arm64"* ]]'

# homeserver.sh: the profiles, without starting Synapse; a copy, so no server of this checkout
# is stopped. `stop` kills the pid in the profile's own folder and no other.
mkdir -p "$tmp/hs/scripts" "$tmp/hs/build/synapse" "$tmp/hs/build/perf-synapse"
cp "$repo/scripts/homeserver.sh" "$tmp/hs/scripts/"
"$tmp/hs/scripts/homeserver.sh" nope start 2>/dev/null; status=$?
check "homeserver.sh: an unknown profile is refused" '[[ "$status" == 2 ]]'
worker; t=$!; worker; q=$!
echo "$t" > "$tmp/hs/build/synapse/homeserver.pid"; echo "$q" > "$tmp/hs/build/perf-synapse/homeserver.pid"
"$tmp/hs/scripts/homeserver.sh" perf stop; status=$?; sleep 1
check "homeserver.sh perf stop: perf's server only" '[[ "$status" == 0 ]] && ! kill -0 "$q" 2>/dev/null && kill -0 "$t" 2>/dev/null'
"$tmp/hs/scripts/homeserver.sh" test stop; status=$?; sleep 1
check "homeserver.sh test stop: the test server" '[[ "$status" == 0 ]] && ! kill -0 "$t" 2>/dev/null'
mkdir -p "$tmp/hs/build/oauth-synapse"; worker; t=$!; worker; q=$!
echo "$t" > "$tmp/hs/build/oauth-synapse/homeserver.pid"; echo "$q" > "$tmp/hs/build/oauth-synapse/account-service.pid"
"$tmp/hs/scripts/homeserver.sh" oauth stop; status=$?; sleep 1
check "homeserver.sh oauth stop: its Synapse and its account service" '[[ "$status" == 0 ]] && ! kill -0 "$t" 2>/dev/null && ! kill -0 "$q" 2>/dev/null'
"$tmp/hs/scripts/homeserver.sh" store stop; status=$?
check "homeserver.sh store stop with nothing running" '[[ "$status" == 0 ]]'
# homeserver.sh oauth with a Synapse that ends at once, and a nohup as on a CI runner, which has no
# window session (2026-12-31): the last lines of its log show, without the secret, and it fails.
mkdir -p "$tmp/hs/bin"; cp "$repo/scripts/test-account-service.py" "$tmp/hs/scripts/"
printf '#!/bin/sh\necho "nohup: can'"'"'t detach from console" >&2; exit 127\n' > "$tmp/hs/bin/nohup"
printf '#!/bin/sh\ncase "$*" in *--generate-config*) echo "port: 8008" > homeserver.yaml ;; *) echo "boom"; grep -o "secret: .*" homeserver.yaml; exit 1 ;; esac\n' > "$tmp/hs/bin/uv"
chmod +x "$tmp/hs/bin/nohup" "$tmp/hs/bin/uv"
out="$(PATH="$tmp/hs/bin:$PATH" OAUTH_HOMESERVER_PORT=59418 "$tmp/hs/scripts/homeserver.sh" oauth start 2>&1)"; status=$?
"$tmp/hs/scripts/homeserver.sh" oauth stop
check "homeserver.sh oauth: a server that does not start shows its log, without the secret" '[[ "$status" == 1 && "$out" == *"the last lines of homeserver.out"*boom*"(secret)"* && "$out" != *nohup* ]] && ! grep -qE "[0-9a-f]{64}" <<<"$out"'
check "homeserver.sh: the old names call it with their profile" 'grep -q "homeserver.sh\" test" "$repo/scripts/test-homeserver.sh" && grep -q "homeserver.sh\" store" "$repo/scripts/store-homeserver.sh"'

(( fails == 0 )) && echo "all simulator-slot tests passed" || { echo "$fails failed"; exit 1; }
