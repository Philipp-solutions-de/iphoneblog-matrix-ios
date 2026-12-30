#!/bin/bash
# The update test (ios#638): a member on the App Store version updates to this one and keeps
# everything. Runs before every submission.
#
#   scripts/update-test.sh <store-worktree> [results-folder]
#
# <store-worktree>: a checkout of branch ai/update-test-121, the store version (v1.2.1-rc1) with
# its half of the test (ai/update-test-110: 1.1, for a member who skipped 1.2). This checkout is the new version with the other half. Both are built as
# the live app (same bundle ID), against the local test server (scripts/homeserver.sh), with
# generated test accounts. Once a newer version is in the store, its tag plus the store half
# (testAPrepareOnTheStoreVersion, from ai/update-test-121, adapted to its screens) becomes the
# store worktree.
#
# Steps, one simulator at a time, each on its own: (1) the store version signs in, reads a room
# and a thread, leaves a room, a long thread and two mentions unread, writes a draft in the room and in the thread and sends the
# app to the background; it writes what it saw to a state file. (2) The new version is installed
# over it, keychain and settings kept, and starts as a phone does: without the test sign-in,
# from what the store version stored; badges only. (3) The new version installed fresh on a second
# simulator, the same account: its badges, to tell a changed count from a lost one. (4) The
# updated app's checks: rooms, threads, the draft, the server's unread counts and pushers.
#
# Step 2's test is testCFirstStartOffline, which only starts the app; it is offline when the
# server is held. UPD_OFFLINE=1: step 2 with the test server held (SIGSTOP), so the first start gets no answer;
# step 3 is left out. UPD_NO_BUILD=1: both builds are there already (build-for-testing).
#
# Takes about 8 minutes on a Mac Studio with both builds done, about 5 more to build them. It
# boots simulators through scripts/build.sh only; on a shared Mac run it inside the simulator
# lock that machine uses for local test runs. Read the results in the folder: the xcresults
# carry screenshots before and after, and one note per step ("upd …").
set -euo pipefail

store="$(cd "${1:?usage: scripts/update-test.sh <store-worktree> [results-folder]}" && pwd)"
new="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "${2:-$new/build/update-test}" && cd "${2:-$new/build/update-test}" && pwd)"
[[ -f "$store/Tests/UITests/UpdateFromStoreUITests.swift" ]] ||
    { echo "update-test.sh: $store has no UpdateFromStoreUITests (branch ai/update-test-121)" >&2; exit 2; }

say() { echo "update-test.sh: $(date +%H:%M:%S) $*" | tee -a "$out/summary.txt"; }
result() { grep -oE "Test Case .*(passed|failed|skipped)|error: .{0,250}" "$1" | tr '\n' ' ' || true; }

# Two simulators of its own, so no other run's simulator is touched (created here, booted by build.sh).
runtime="$(xcrun simctl list runtimes | grep -oE 'com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]+' | tail -1)"
simulator() {
    local id
    id="$(xcrun simctl list devices | grep -F "iPhone 17 Pro ($1)" | grep -oE '[0-9A-F-]{36}' | head -1 || true)"
    [[ -n "$id" ]] || id="$(xcrun simctl create "iPhone 17 Pro ($1)" "iPhone 17 Pro" "$runtime")"
    echo "$id"
}
updated="$(simulator "update test")"
fresh="$(simulator "update test 2")"

if [[ "${UPD_NO_BUILD:-}" != 1 ]]; then
    for tree in "$store" "$new"; do
        say "build-for-testing $(basename "$tree")"
        (cd "$tree" && IPHONEBLOG_APP=live scripts/configure.sh >/dev/null && scripts/build.sh build-for-testing) \
            > "$out/build-$(basename "$tree").log" 2>&1 || { say "build failed, see $out"; exit 1; }
    done
fi

cd "$new"
stop() {
    [[ -f build/synapse/homeserver.pid ]] && kill -CONT "$(cat build/synapse/homeserver.pid)" 2>/dev/null || true
    scripts/homeserver.sh test stop >/dev/null 2>&1 || true
    xcrun simctl shutdown "$updated" 2>/dev/null || true
    xcrun simctl shutdown "$fresh" 2>/dev/null || true
}
trap stop EXIT
scripts/homeserver.sh test start > "$out/homeserver.log" 2>&1
set -a; . build/test-homeserver.env; set +a
export TEST_RUNNER_UPD_STATE="$out/state.json" NO_RETRY=1 TEST_WITHOUT_BUILDING=1
rm -f "$TEST_RUNNER_UPD_STATE"

step() { # name, tree, device, test, extra environment
    local name=$1 tree=$2 device=$3 test=$4; shift 4
    (cd "$tree" && env DEVICE="$device" UI_ONLY="UpdateFromStoreUITests/$test" "$@" scripts/build.sh ui) > "$out/$name.log" 2>&1 || true
    rm -rf "$out/$name.xcresult"; cp -R "$tree/build/ui.xcresult" "$out/$name.xcresult" 2>/dev/null || true
    say "$name: $(result "$out/$name.log")"
    xcrun simctl shutdown "$device" 2>/dev/null || true
}

step 1-store-prepares "$store" "$updated" testAPrepareOnTheStoreVersion UPD_UNINSTALL=1
[[ -s "$TEST_RUNNER_UPD_STATE" ]] || { say "the store version wrote no state; no update"; exit 1; }
if [[ "${UPD_OFFLINE:-}" == 1 ]]; then
    kill -STOP "$(cat build/synapse/homeserver.pid)"; say "test server held"
    step 2-first-start-offline "$new" "$updated" testCFirstStartOffline UPD_KEEP=1 TEST_RUNNER_UPD_OFFLINE=1
    kill -CONT "$(cat build/synapse/homeserver.pid)"; say "test server released"
else
    step 2-first-start "$new" "$updated" testCFirstStartOffline UPD_KEEP=1
    xcrun simctl erase "$fresh" # a fresh install: nothing of an earlier run stays
    step 3-fresh-install "$new" "$fresh" testDFreshInstallBadge
fi
step 4-checks "$new" "$updated" testBFirstStartAfterUpdate UPD_KEEP=1
say "done; results in $out"
