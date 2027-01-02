#!/usr/bin/env bash
# A fixed number of booted simulators per Mac, however many runner instances and Claude sessions
# it has (docs/mac-runner.md, "Simulator slots"). One script for both:
#
#   CI       setup.sh installs it twice, as the runner's hooks:
#              job-started.sh    before every job: wait for a free simulator slot, take it
#              job-completed.sh  after every job: shut the simulator down, give the slot back
#   session  scripts/build.sh runs `simulator-slot.sh take|give` with SIMULATOR_SLOT_CLASS=session
#            around every action that boots a simulator (test, ui, integration)
#
# Two booted simulators filled the MacBook Pro's 16 GB (5.5 of 6 GB swap, load 335, 2026-12-02;
# PR #113); two session simulators and CI's put the Mac Studio's swap at 15.8 of 17.4 GB, load
# up to 949 (2026-12-06). Only the CI jobs that boot one take a slot: `test` (build.yml's test
# shards) and `perf` (perf.yml); the rest, "Build" above all, run beside it. A new CI job that
# boots a simulator goes into SLOT_JOBS. The hooks live on the Mac, not in the checkout, so a
# run started from an old branch waits for the slot too.
#
# **Shared slots** (the Mac Studio): the directory SIMULATOR_SLOT_SHARED (default
# /Users/Shared/ios-simulator-slots, sticky and writable by everyone) holds a file `slots` that
# gives each class its slot numbers, one line per class:
#
#   ci 1
#   session 2 3
#
# Slot n is the directory "<shared>/n". A class takes only its own numbers, so a session never
# takes CI's slot. `simulator-slot.sh init "ci 1" "session 2 3"` makes the directory and the file.
# **Own slots** (the MacBook Pro, no shared directory): SIMULATOR_SLOTS slots for CI under
# SIMULATOR_SLOT (default ~/.ci-simulator-slot; slot n > 1 is "<it>-n"); sessions take none.
#
# Each slot is a directory holding the holder's pid and its start time: the
# job's Runner.Worker, or the build.sh that took it. Whoever writes the file `taken` in it has
# the slot (`claim`, below). A holder that is gone (a crashed runner, a
# killed job, a session's Ctrl-C or kill -9) counts as gone, and the next taker shuts down the
# simulator it left booted and takes the slot over.
#
#   SIMULATOR_SLOT_CLASS  ci (default) or session
#   SIMULATOR_SLOT_SHARED the shared directory (the tests set their own)
#   SIMULATOR_SLOT        own slots: the first slot's directory
#   SIMULATOR_SLOTS       own slots: how many (default 1)
#   SLOT_WORKER_PID       the holder's pid (default: the Runner.Worker this hook runs under;
#                         build.sh passes its own)
#   SLOT_DEVICE           the holder's simulator (udid), shut down when the slot is given back
#
# **One simulator per session slot** (#431): `held` prints the number of the slot the holder
# holds, and build.sh names its simulator after it ("iPhone 17 Pro (slot 2)"), so two sessions
# never share one and a run never resets or shuts down another slot's simulator. A holder that
# picks its simulator after taking the slot records it with `device <udid>`.
#   DEVICE_NAME           CI: this instance's simulator (its .env), shut down after the job
set -uo pipefail
class="${SIMULATOR_SLOT_CLASS:-ci}"
shared="${SIMULATOR_SLOT_SHARED:-/Users/Shared/ios-simulator-slots}"
# test-helper and test-helper-again run the test shard's steps (build.yml): a helper Mac's shard and
# its fallback on our Macs, which without a slot ran beside another shard (2026-12-29).
# test-simulator-slot.sh checks that every job booting a simulator is here.
SLOT_JOBS=" test perf test-helper test-helper-again "

if [[ -f "$shared/slots" ]]; then
    mode=shared
    numbers="$(awk -v c="$class" '$1 == c { $1 = ""; print }' "$shared/slots" | tr -s ' ' | sed 's/^ //')"
else
    mode=own
    base="${SIMULATOR_SLOT:-$HOME/.ci-simulator-slot}"
    slots="${SIMULATOR_SLOTS:-1}"
    [[ "$slots" =~ ^[1-9]$ ]] || slots=1
    if [[ "$class" == ci ]]; then numbers="$(seq 1 "$slots" | paste -sd ' ' -)"; else numbers=""; fi
fi
count="$(wc -w <<< "$numbers" | tr -d ' ')"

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

slot_dir() {
    if [[ "$mode" == shared ]]; then echo "$shared/$1"
    elif [[ "$1" == 1 ]]; then echo "$base"
    else echo "$base-$1"; fi
}
holder() { cat "$1/pid" 2>/dev/null; }
# When a process started, the same text for the same process whoever asks: a second answer that
# differs makes a live holder look gone, and its slot is taken from it. On Linux from the kernel's
# own count, because ps works the time out anew on each call and can be a second off
# (test-simulator-slot.sh on GitHub's Ubuntu, red now and then since 2026-12-28). On a Mac from
# ps, in the C locale: in a German one it writes "Mi. 30 Dez." for the same moment.
started() {
    if [[ -r "/proc/$1/stat" ]]; then sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | cut -d ' ' -f 20
    else LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null; fi
}
# ps, not kill -0: kill -0 fails on another user's live process (CI's worker seen from a session).
alive() { # slot directory
    local h s
    h="$(holder "$1")"
    [[ -n "$h" ]] || return 1
    s="$(started "$h")"
    [[ -n "$s" ]] || return 1
    # A pid the system gave to a new process since: the holder is gone.
    [[ ! -f "$1/started" || "$(cat "$1/started")" == "$s" ]]
}
age() { # seconds since the directory was made
    local m
    m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || { echo 0; return; }
    [[ "$m" =~ ^[0-9]+$ ]] || { echo 0; return; }
    echo $(( $(date +%s) - m ))
}
# Shut a simulator down unless a live holder of another slot runs the same one (two sessions
# without their own DEVICE_NAME share "iPhone 17 Pro").
shutdown_device() { # udid, the slot directory it came from
    local udid="$1" n d
    [[ -n "$udid" && -z "${SIMULATOR_SLOT_NO_SHUTDOWN:-}" ]] || return 0
    for n in $numbers; do
        d="$(slot_dir "$n")"
        [[ "$d" != "$2" && "$(cat "$d/device" 2>/dev/null)" == "$udid" ]] && alive "$d" && return 0
    done
    xcrun simctl shutdown "$udid" 2>/dev/null || true
}
# The first to make the file $1 gets it, everyone else a failure. The shell opens it with O_EXCL,
# so the system decides. mkdir alone does not decide everywhere: Ubuntu 26.04's (uutils) also says
# yes when somebody else made the directory in the same moment, and two runs then had one slot.
claim() { ( set -C; echo "$$" > "$1" ) 2>/dev/null; }
held_by() {
    local n d
    for n in $numbers; do d="$(slot_dir "$n")"; cat "$d/job" 2>/dev/null || true; done | paste -sd ';' -
}

take() {
    if [[ "$class" == ci && "$SLOT_JOBS" != *" ${GITHUB_JOB:-} "* ]]; then
        echo "simulator slot: not needed by job ${GITHUB_JOB:-?}"
        return 0
    fi
    if (( count == 0 )); then
        [[ "$class" == ci ]] && echo "simulator slot: no $class slots in $shared/slots; none taken"
        return 0
    fi
    local me waited=0 n d h told=no what
    me="$(worker_pid)"
    if [[ "$class" == ci ]]; then
        what="${RUNNER_NAME:-?} run ${GITHUB_RUN_ID:-?} job ${GITHUB_JOB:-?}"
    else
        what="${SLOT_WHAT:-session pid $me}"
    fi
    for n in $numbers; do
        [[ "$(holder "$(slot_dir "$n")")" == "$me" ]] && { echo "simulator slot: already ours"; return 0; }
    done
    while :; do
        for n in $numbers; do
            d="$(slot_dir "$n")"
            if mkdir "$d" 2>/dev/null && claim "$d/taken"; then
                chmod 755 "$d"
                started "$me" > "$d/started"
                echo "${SLOT_DEVICE:-}" > "$d/device"
                echo "$what" > "$d/job"
                echo "$me" > "$d/pid"   # last: a slot with a pid is complete
                echo "simulator slot: $n ($class) taken by ${RUNNER_NAME:-$what} after ${waited} s"
                return 0
            fi
            h="$(holder "$d")"
            if [[ -z "$h" ]] && (( $(age "$d") < 10 )); then :   # its holder is writing it
            elif ! alive "$d"; then
                # One taker clears it. Shutting the simulator down takes seconds, and a second taker
                # doing the same would then remove the slot the first one has just taken.
                if ! claim "$d/takeover"; then
                    (( $(age "$d/takeover") < 300 )) || rm -f "$d/takeover"   # that taker died
                    continue
                fi
                # Cleared and taken by another between our look and our claim: it is theirs.
                [[ "$(holder "$d")" == "$h" ]] || { rm -f "$d/takeover"; continue; }
                echo "simulator slot: $n's holder ${h:-?} ($(cat "$d/job" 2>/dev/null)) is gone; taking it over"
                shutdown_device "$(cat "$d/device" 2>/dev/null)" "$d"
                rm -rf "$d" || { echo "simulator slot: cannot remove $d" >&2; sleep 5; }
                continue 2
            fi
        done
        if [[ "$class" == ci ]]; then
            (( waited % 60 == 0 )) &&
                echo "simulator slot: all $count held ($(held_by)); waiting (${waited} s)"
        elif [[ "$told" == no ]]; then
            echo "simulator slot: all $count session slots held ($(held_by)); waiting for one" >&2
            told=yes
        fi
        sleep 5
        waited=$(( waited + 5 ))
    done
}

give() {
    local me n d what
    me="$(worker_pid)"
    for n in $numbers; do
        d="$(slot_dir "$n")"
        [[ "$(holder "$d")" == "$me" ]] || continue
        what="$(cat "$d/job" 2>/dev/null || echo "pid $me")"
        if [[ -z "${SIMULATOR_SLOT_NO_SHUTDOWN:-}" ]]; then
            if [[ "$class" == ci ]] && (( count == 1 )); then
                # Only the holder has a simulator booted; shut down whatever this user has running.
                xcrun simctl shutdown all 2>/dev/null || true
            elif [[ "$class" == ci && -n "${DEVICE_NAME:-}" ]]; then
                # Another job's simulator may run beside it: only this instance's own.
                xcrun simctl shutdown "$DEVICE_NAME" 2>/dev/null || true
            else
                shutdown_device "$(cat "$d/device" 2>/dev/null)" "$d"
            fi
        fi
        rm -rf "$d"
        echo "simulator slot: $n ($class) given back by ${RUNNER_NAME:-$what}"
    done
}

held() { # the number of the slot this holder holds, or nothing
    local me n
    me="$(worker_pid)"
    for n in $numbers; do
        [[ "$(holder "$(slot_dir "$n")")" == "$me" ]] && { echo "$n"; return 0; }
    done
}

device() { # udid: the holder's simulator, chosen after it took the slot
    local me n d
    me="$(worker_pid)"
    for n in $numbers; do
        d="$(slot_dir "$n")"
        [[ "$(holder "$d")" == "$me" ]] && echo "$1" > "$d/device"
    done
}

# The shared directory: sticky and writable by everyone, so CI's user and the owner's sessions
# both make slots in it and only the maker removes one.
init() { # "ci 1" "session 2 3" …
    (( $# > 0 )) || { echo "usage: $0 init \"ci 1\" \"session 2 3\"" >&2; exit 2; }
    mkdir -p "$shared" && chmod 1777 "$shared" || exit 1
    printf '# Simulator slots per class (docs/mac-runner.md, "Simulator slots")\n' > "$shared/slots.new"
    printf '%s\n' "$@" >> "$shared/slots.new"
    chmod 644 "$shared/slots.new" && mv "$shared/slots.new" "$shared/slots"
    echo "simulator slots in $shared:"; grep -v '^#' "$shared/slots"
}

status() { # every class's slots
    local n d
    for n in $(if [[ "$mode" == shared ]]; then awk '!/^#/ { $1 = ""; print }' "$shared/slots"; else echo "$numbers"; fi); do
        d="$(slot_dir "$n")"
        if [[ ! -d "$d" ]]; then echo "$n free"
        elif alive "$d"; then echo "$n held by $(holder "$d") ($(cat "$d/job" 2>/dev/null))"
        else echo "$n stale ($(cat "$d/job" 2>/dev/null)), free for the next taker"; fi
    done
}

case "${1:-$(basename "$0")}" in
take|job-started.sh) take ;;
give|job-completed.sh) give ;;
init) shift; init "$@" ;;
status) status ;;
held) held ;;
device) device "${2:-}" ;;
*) echo "usage: $0 take|give|held|device <udid>|status|init (or install as job-started.sh / job-completed.sh)" >&2; exit 2 ;;
esac
exit 0
