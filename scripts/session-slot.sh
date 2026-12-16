#!/usr/bin/env bash
# A simulator slot for a local run, before it boots a simulator (docs/mac-runner.md, "Simulator
# slots"). On the Mac Studio local sessions share two slots, and CI has a third of its own;
# a run that finds none free waits. Sourced by build.sh, perf.sh and store-screenshots.sh:
#
#   session_slot_take <udid> <what>   wait for a free session slot and take it; from then on the
#                                     script's exit (also a failure or Ctrl-C) shuts <udid> down
#                                     and gives the slot back
#                                     <udid> may be empty: the run picks its simulator after it
#                                     has the slot (build.sh, one simulator per slot) and names
#                                     it with session_slot_device; SESSION_SLOT_NUMBER is then the
#                                     slot's number (empty without a slot)
#   session_slot_device <udid>        the run's simulator, shut down when the slot is given back
#   session_slot_exit_hook <command>  more to do on exit (build.sh: stop the fixture server)
#
# CI takes its slot in the runner's hook (scripts/mac-runner/simulator-slot.sh), so a CI run
# takes none here; nor does a Mac without the shared slot directory (the MacBook Pro, a laptop).

SESSION_SLOT_HELD=no
SESSION_SLOT_EXIT=":"
SESSION_SLOT_NUMBER=""

session_slot_take() { # udid, what
    [[ "${CI:-}" != true && "$SESSION_SLOT_HELD" == no ]] || return 0
    local script
    script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mac-runner/simulator-slot.sh"
    SIMULATOR_SLOT_CLASS=session SLOT_WORKER_PID=$$ SLOT_DEVICE="$1" SLOT_WHAT="$2 (pid $$)" \
        "$script" take >&2 || return 1
    SESSION_SLOT_SCRIPT="$script"
    SESSION_SLOT_DEVICE="$1"
    SESSION_SLOT_HELD=yes
    SESSION_SLOT_NUMBER="$(SIMULATOR_SLOT_CLASS=session SLOT_WORKER_PID=$$ "$script" held)"
    # An exit trap the script set before (perf.sh: stop its servers) still runs.
    local before
    before="$(trap -p EXIT)"
    if [[ -n "$before" && "$before" != *session_slot_on_exit* ]]; then
        eval "set -- $before"
        SESSION_SLOT_EXIT="$3"
    fi
    trap session_slot_on_exit EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
}

session_slot_device() { # udid
    [[ "$SESSION_SLOT_HELD" == yes ]] || return 0
    SESSION_SLOT_DEVICE="$1"
    SIMULATOR_SLOT_CLASS=session SLOT_WORKER_PID=$$ "$SESSION_SLOT_SCRIPT" device "$1"
}

session_slot_exit_hook() {
    SESSION_SLOT_EXIT="$1"
    trap session_slot_on_exit EXIT
}

session_slot_on_exit() {
    local status=$?
    eval "$SESSION_SLOT_EXIT" || true
    if [[ "$SESSION_SLOT_HELD" == yes ]]; then
        SIMULATOR_SLOT_CLASS=session SLOT_WORKER_PID=$$ SLOT_DEVICE="$SESSION_SLOT_DEVICE" \
            "$SESSION_SLOT_SCRIPT" give >&2 || true
        SESSION_SLOT_HELD=no
    fi
    return "$status"
}
