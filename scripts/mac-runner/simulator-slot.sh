#!/usr/bin/env bash
# A fixed number of booted simulators per Mac, however many runner instances it has
# (docs/mac-runner.md, "Simulator slots"). setup.sh installs this file twice, as the runner's
# hooks:
#
#   job-started.sh    before every job: wait for a free simulator slot on this Mac, take it
#   job-completed.sh  after every job: shut this instance's simulator down, give the slot back
#
# Two booted simulators filled the MacBook Pro's 16 GB (5.5 of 6 GB swap, load 335, 2026-12-02;
# PR #113). Only the jobs that boot one take the slot: `test` (build.yml's test shards) and
# `perf` (perf.yml); the rest, "Build" above all, run beside it, so the second instance builds
# the next run while the first tests. A new job that boots a simulator goes into SLOT_JOBS. The hooks live on the Mac,
# not in the checkout, so a run started from an old branch waits for the slot too.
#
# A Mac has SIMULATOR_SLOTS slots (its runner .env; setup.sh writes 1 on the MacBook Pro and 2
# on the Mac Studio, which has 32 GB). Each slot is a directory (mkdir is atomic) holding the pid
# of the job's Runner.Worker; a holder whose worker is gone (a crashed runner, a killed job)
# counts as gone.
#
#   SIMULATOR_SLOT   the first slot's directory (default ~/.ci-simulator-slot; the tests set
#                    their own); slot n > 1 is "<it>-n"
#   SIMULATOR_SLOTS  how many slots this Mac has (default 1)
#   SLOT_WORKER_PID  the worker's pid (default: the Runner.Worker this hook runs under)
#   DEVICE_NAME      this instance's simulator (its .env), shut down after the job
set -uo pipefail
base="${SIMULATOR_SLOT:-$HOME/.ci-simulator-slot}"
slots="${SIMULATOR_SLOTS:-1}"
[[ "$slots" =~ ^[1-9]$ ]] || slots=1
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

slot_dir() { if [[ "$1" == 1 ]]; then echo "$base"; else echo "$base-$1"; fi; }
holder() { cat "$1/pid" 2>/dev/null; }
age() { # seconds since the directory was made
    local m
    m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || { echo 0; return; }
    [[ "$m" =~ ^[0-9]+$ ]] || { echo 0; return; }
    echo $(( $(date +%s) - m ))
}

take() {
    if [[ "$SLOT_JOBS" != *" ${GITHUB_JOB:-} "* ]]; then
        echo "simulator slot: not needed by job ${GITHUB_JOB:-?}"
        return 0
    fi
    local me waited=0 n d h
    me="$(worker_pid)"
    for n in $(seq 1 "$slots"); do
        [[ "$(holder "$(slot_dir "$n")")" == "$me" ]] && { echo "simulator slot: already ours"; return 0; }
    done
    while :; do
        for n in $(seq 1 "$slots"); do
            d="$(slot_dir "$n")"
            if mkdir "$d" 2>/dev/null; then
                echo "$me" > "$d/pid"
                echo "${RUNNER_NAME:-?} run ${GITHUB_RUN_ID:-?} job ${GITHUB_JOB:-?}" > "$d/job"
                echo "simulator slot: $n of $slots taken by ${RUNNER_NAME:-this instance} after ${waited} s"
                return 0
            fi
            h="$(holder "$d")"
            if [[ -z "$h" ]] && (( $(age "$d") < 10 )); then :   # its holder is writing the pid
            elif [[ -z "$h" ]] || ! kill -0 "$h" 2>/dev/null; then
                echo "simulator slot: $n's holder ${h:-?} is gone; taking it over"
                rm -rf "$d"
                continue 2
            fi
        done
        if (( waited % 60 == 0 )); then
            echo "simulator slot: all $slots held ($(for n in $(seq 1 "$slots"); do cat "$(slot_dir "$n")/job" 2>/dev/null; done | paste -sd ';' -)); waiting (${waited} s)"
        fi
        sleep 5
        waited=$(( waited + 5 ))
    done
}

give() {
    local me n d
    me="$(worker_pid)"
    for n in $(seq 1 "$slots"); do
        d="$(slot_dir "$n")"
        [[ "$(holder "$d")" == "$me" ]] || continue
        if [[ -z "${SIMULATOR_SLOT_NO_SHUTDOWN:-}" ]]; then
            if (( slots == 1 )); then
                # Only the holder has a simulator booted; shut down whatever this user has running.
                xcrun simctl shutdown all 2>/dev/null || true
            elif [[ -n "${DEVICE_NAME:-}" ]]; then
                # Another job's simulator may run beside it: only this instance's own.
                xcrun simctl shutdown "$DEVICE_NAME" 2>/dev/null || true
            fi
        fi
        rm -rf "$d"
        echo "simulator slot: $n given back by ${RUNNER_NAME:-this instance}"
    done
}

case "${1:-$(basename "$0")}" in
take|job-started.sh) take ;;
give|job-completed.sh) give ;;
*) echo "usage: $0 take|give (or install as job-started.sh / job-completed.sh)" >&2; exit 2 ;;
esac
exit 0
