#!/usr/bin/env bash
# One booted simulator per Mac, however many runner instances it has (docs/mac-runner.md,
# "One simulator at a time"). setup.sh installs this file twice, as the runner's hooks:
#
#   job-started.sh    before every job: wait for the Mac's one simulator slot, then take it
#   job-completed.sh  after every job: shut this instance's simulator down, give the slot back
#
# Two booted simulators filled the MacBook Pro's 16 GB (5.5 of 6 GB swap, load 335, 2026-12-02;
# PR #113). Only the jobs that boot one take the slot: `test` (build.yml's test shards) and
# `perf` (perf.yml); the rest, "Build" above all, run beside it, so the second instance builds
# the next run while the first tests. A new job that boots a simulator goes into SLOT_JOBS. The hooks live on the Mac,
# not in the checkout, so a run started from an old branch waits for the slot too.
#
# The slot is a directory (mkdir is atomic) holding the pid of the job's Runner.Worker. A holder
# whose worker is gone (a crashed runner, a killed job) counts as gone.
#
#   SIMULATOR_SLOT   the slot's directory (default ~/.ci-simulator-slot; the tests set their own)
#   SLOT_WORKER_PID  the worker's pid (default: the Runner.Worker this hook runs under)
set -uo pipefail
slot="${SIMULATOR_SLOT:-$HOME/.ci-simulator-slot}"
SLOT_JOBS=" test perf "

worker_pid() {
    if [[ -n "${SLOT_WORKER_PID:-}" ]]; then echo "$SLOT_WORKER_PID"; return; fi
    local pid=$$ cmd
    while [[ "$pid" -gt 1 ]]; do
        cmd="$(ps -o command= -p "$pid" 2>/dev/null)"
        [[ "$cmd" == *Runner.Worker* ]] && { echo "$pid"; return; }
        pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
        [[ -n "$pid" ]] || break
    done
    echo $$   # outside a runner (by hand): this shell
}

holder() { cat "$slot/pid" 2>/dev/null; }

take() {
    if [[ "$SLOT_JOBS" != *" ${GITHUB_JOB:-} "* ]]; then
        echo "simulator slot: not needed by job ${GITHUB_JOB:-?}"
        return 0
    fi
    local me waited=0 h
    me="$(worker_pid)"
    until mkdir "$slot" 2>/dev/null; do
        h="$(holder)"
        if [[ -n "$h" && "$h" == "$me" ]]; then echo "simulator slot: already ours"; return 0; fi
        if [[ -z "$h" ]] && (( waited < 10 )); then :   # its holder is writing the pid
        elif [[ -z "$h" ]] || ! kill -0 "$h" 2>/dev/null; then
            echo "simulator slot: its holder ${h:-?} is gone; taking it over"
            rm -rf "$slot"
            continue
        fi
        (( waited % 60 == 0 )) && echo "simulator slot: held by $(cat "$slot/job" 2>/dev/null || echo "pid $h"); waiting (${waited} s)"
        sleep 5
        waited=$(( waited + 5 ))
    done
    echo "$me" > "$slot/pid"
    echo "${RUNNER_NAME:-?} run ${GITHUB_RUN_ID:-?} job ${GITHUB_JOB:-?}" > "$slot/job"
    echo "simulator slot: taken by ${RUNNER_NAME:-this instance} after ${waited} s"
}

give() {
    local me
    me="$(worker_pid)"
    [[ "$(holder)" == "$me" ]] || return 0
    # Only the holder has a simulator booted; shut down whatever this user has running.
    if [[ -z "${SIMULATOR_SLOT_NO_SHUTDOWN:-}" ]]; then
        xcrun simctl shutdown all 2>/dev/null || true
    fi
    rm -rf "$slot"
    echo "simulator slot: given back by ${RUNNER_NAME:-this instance}"
}

case "${1:-$(basename "$0")}" in
take|job-started.sh) take ;;
give|job-completed.sh) give ;;
*) echo "usage: $0 take|give (or install as job-started.sh / job-completed.sh)" >&2; exit 2 ;;
esac
exit 0
