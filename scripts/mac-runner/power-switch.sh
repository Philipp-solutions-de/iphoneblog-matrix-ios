#!/bin/sh
# A laptop takes jobs only on power (docs/mac-runner.md, "On a laptop"). Runs as root from the
# LaunchDaemon de.iphoneblog.ci-runner.power at boot and every 30 seconds, only on a Mac with
# a battery; installed by setup.sh.
#
# On power: starts every runner, once Xcode is ready (xcode-upkeep.sh leaves the file
# xcode-ready). On battery: stops each instance that has no job at once, so it takes no new
# one, and lets the instances with a job finish it. Jobs already queued on this Mac's label
# (a run's test shards after its build) then go to those, one after the other, and are never
# stranded. Once no job has run for two checks in a row (a minute), the last ones stop too.
#
# Every GitHub runner on this Mac counts: the walled-off instances of user ci (LaunchDaemons
# de.iphoneblog.ci-runner, -2 …) and a runner a user installed with the runner's own svc.sh
# (LaunchAgents actions.runner.*, such as trebuchet-testlab's m1lab).
set -eu
dir="/Library/Application Support/ci-runner"
log() { echo "$(date '+%F %T') $*"; }

daemons() { # the walled-off instances: "system/<label> <plist>"
    for plist in /Library/LaunchDaemons/de.iphoneblog.ci-runner.plist /Library/LaunchDaemons/de.iphoneblog.ci-runner-[0-9]*.plist; do
        [ -f "$plist" ] && echo "system/$(basename "$plist" .plist) $plist"
    done
    return 0
}
agents() { # runners installed by svc.sh: "gui/<uid>/<label> <plist>", only while that user is signed in
    for plist in /Users/*/Library/LaunchAgents/actions.runner.*.plist; do
        [ -f "$plist" ] || continue
        uid="$(stat -f %u "$plist")"
        launchctl print "gui/$uid" >/dev/null 2>&1 || continue
        echo "gui/$uid/$(basename "$plist" .plist) $plist"
    done
    return 0
}
services() { daemons; agents; }

# A hold counts as battery: while /Users/Shared/ci-runner-hold exists (any user may create it,
# e.g. trebuchet-testlab's ./lab before a game run that must not share the Mac), the runners
# finish their run, stop, and start again once the file is gone.
hold=/Users/Shared/ci-runner-hold
on_power() { [ ! -e "$hold" ] && pmset -g ps | head -1 | grep -q "'AC Power'"; }

# The CPU gate (infra docs/runners.md, "The CPU gate"): on the MacBook Pro a root daemon closes
# it when the Mac is away from home, on battery or Thorsten is using it. The runners obey only
# the first two (Thorsten, 2026-12-01: CI runs while he works, at normal priority); the reason
# `active` alone leaves them running. Closed for another reason means stop at once, a job in the
# middle included: every runner out, then every process of the user ci (the job, its simulators,
# its build service). A Mac without the gate (the Mac Studio) has no state file.
gate=/Users/Shared/cpu-gate/state
gate_closed() {
    [ -f "$gate" ] && [ "$(head -1 "$gate")" = closed ] || return 1
    [ -n "$(sed -n 2p "$gate" | tr ' ' '\n' | grep -vx active | grep .)" ]
}
# On a helper Mac laptop (setup.sh --helper writes xcode-version) macOS Game Mode stops the
# runners at once, as on the Mac Studio (studio-switch.sh). The MacBook Pro keeps its rules.
gpc=/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl
game_on() {
    [ -f "$dir/xcode-version" ] || return 1
    "$gpc" game-mode status 2>/dev/null | head -1 | tr -d '\033' | grep -Eq '^Game mode is (\[[0-9;]*m)?on'
}
if gate_closed || game_on; then
    rm -f "$dir/idle-on-battery"
    if game_on; then why="Game Mode on"; else why="gate closed ($(sed -n 2p "$gate"))"; fi
    services | while read -r target plist; do
        if launchctl print "$target" >/dev/null 2>&1; then
            launchctl bootout "$target" && log "$why: $target stopped"
        fi
    done
    if pgrep -u ci >/dev/null 2>&1; then
        pkill -TERM -u ci
        for _ in 1 2 3 4 5; do pgrep -u ci >/dev/null 2>&1 || break; sleep 1; done
        pkill -KILL -u ci 2>/dev/null || true
        log "$why: every process of ci ended"
    fi
    exit 0
fi
job_running() { pgrep -f 'Runner\.Worker' >/dev/null 2>&1; }
has_job() { # plist → true while that runner's own Runner.Worker runs
    wd="$(plutil -extract WorkingDirectory raw -o - "$1" 2>/dev/null)" || return 1
    pgrep -f "$wd/bin/Runner\.Worker" >/dev/null 2>&1
}

if on_power; then
    rm -f "$dir/idle-on-battery"
    services | while read -r target plist; do
        # The walled-off instances wait for Xcode; a user's own runner does not need it.
        case "$target" in system/*) [ -f "$dir/xcode-ready" ] || continue ;; esac
        if ! launchctl print "$target" >/dev/null 2>&1; then
            launchctl bootstrap "${target%/*}" "$plist" && log "on power: $target started"
        fi
    done
    exit 0
fi

# On battery.
why="on battery"; [ -e "$hold" ] && why="on hold"
# launchctl print answers 113 for a service that is not loaded; under set -e that must not end
# the script, so the loop ends with true.
running="$(services | while read -r target plist; do
    if launchctl print "$target" >/dev/null 2>&1; then echo "$target $plist"; fi; done; true)"
[ -n "$running" ] || exit 0
if job_running; then
    rm -f "$dir/idle-on-battery"
    echo "$running" | while read -r target plist; do
        if has_job "$plist"; then
            log "$why: $target finishes its job"
        else
            launchctl bootout "$target" && log "$why: $target stopped (no job)"
        fi
    done
    exit 0
fi
if [ ! -f "$dir/idle-on-battery" ]; then
    touch "$dir/idle-on-battery"
    exit 0
fi
echo "$running" | while read -r target plist; do
    launchctl bootout "$target" && log "$why: $target stopped"
done
rm -f "$dir/idle-on-battery"
