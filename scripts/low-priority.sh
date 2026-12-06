#!/usr/bin/env bash
# Builds, tests and simulators at the lowest CPU priority on Thorsten's Mac (Thorsten,
# 2026-11-21), so a test run never slows the machine he works on. Sourced by build.sh and
# perf.sh:
#
#   lowprio xcodebuild …        runs a command with `nice -n 20`
#   lower_simulator [udid]      renices the build services and, given a udid, that simulator's
#                               process tree to 20
#   lower_start [udid]          keeps lowering them every 20 s, so the app and the test runner
#   lower_stop                  the simulator starts later are lowered too; lower_stop ends it
#
# nice 20, not the background QoS class (`taskpolicy -b`): background QoS keeps a job on the
# efficiency cores and throttles its I/O, and on a busy Mac it starved builds to 50 minutes and
# more (Thorsten, 2026-12-06). nice 20 still yields to everything he runs. A process renice can
# not raise again without root, so perf.sh lowers only the build services, never the simulator
# it measures.
#
# GitHub's hosted runners keep normal priority: nobody works on them, and CI time counts.
# IPHONEBLOG_PRIORITY=normal turns it off anywhere; perf.sh measures at normal priority.

lowprio_on() {
    [[ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]] || return 1
    if [[ "${RUNNER_ENVIRONMENT:-}" == self-hosted ]]; then
        # The runner Macs run CI at nice 20 on every core (the Mac Studio) or at normal priority
        # (the MacBook Pro), which the runner service gives every process it starts (Thorsten, 2026-11-28: on the efficiency cores alone a test shard on
        # the Mac Studio ran past its 90 minutes). Only a Mac set up with --priority background
        # (MAC_PRIORITY in its runner .env) adds the background QoS class.
        [[ "${MAC_PRIORITY:-nice}" == background ]] || return 1
    else
        [[ "${IPHONEBLOG_PRIORITY:-low}" != normal ]] || return 1
    fi
    return 0
}

lowprio() {
    if lowprio_on; then nice -n 20 "$@"; else "$@"; fi
}

# Every descendant of a process, depth first.
lowprio_tree() {
    local pid
    for pid in $(pgrep -P "$1" 2>/dev/null); do
        # Silent when the loop that reads this ends first (hundreds of "Broken pipe" lines).
        echo "$pid" 2>/dev/null
        lowprio_tree "$pid"
    done
}

lower_simulator() {
    lowprio_on || return 0
    local udid="${1:-}" pid p
    # No udid, no simulator: never every simulator on the machine, other sessions' included.
    [[ -n "$udid" ]] && for pid in $(pgrep -f "launchd_sim.*${udid}" 2>/dev/null); do
        for p in "$pid" $(lowprio_tree "$pid"); do renice 20 -p "$p" >/dev/null 2>&1 || true; done
    done
    for pid in $(pgrep -x XCBBuildService 2>/dev/null) $(pgrep -x SWBBuildService 2>/dev/null); do
        renice 20 -p "$pid" >/dev/null 2>&1 || true
    done
}

lower_start() {
    lowprio_on || return 0
    lower_stop
    # $$ is the calling script: the loop ends with it, also when it is stopped or fails.
    ( while kill -0 $$ 2>/dev/null; do lower_simulator "${1:-}"; sleep 20; done ) &
    LOWPRIO_LOOP=$!
}

lower_stop() {
    [[ -n "${LOWPRIO_LOOP:-}" ]] && kill "$LOWPRIO_LOOP" 2>/dev/null
    LOWPRIO_LOOP=
    return 0
}
