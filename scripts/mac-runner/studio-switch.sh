#!/bin/sh
# The Mac Studio's runners give way to games (docs/mac-runner.md, "The Mac Studio and Game
# Mode"). Runs as root from the LaunchDaemon de.iphoneblog.ci-runner.studio, always, on a Mac
# without a battery; installed by setup.sh. Thorsten, 2026-12-03: "Studio helps when no Gaming
# Mode is active. When Gaming Mode becomes active: The builder/simulators have to stop".
# Checks every second:
#
# - Game Mode off: every instance runs, once Xcode is ready. pick-runner.sh still sends work to
#   the MacBook Pro first.
# - Game Mode turns on: every instance stops at once. launchd sends each runner SIGTERM; the
#   runner cancels its job and reports "The runner has received a shutdown signal" to GitHub,
#   so the job fails at once instead of hanging, and GitHub sees the runner offline and sends
#   new work to the MacBook Pro. Whatever of the user ci is left after STOP_GRACE seconds (the
#   build, the simulators, CoreSimulator) gets SIGKILL. requeue.yml reruns the failed jobs
#   once the run has ended.
# - While Game Mode stays on: every round stops any instance xcode-upkeep.sh may have started,
#   and kills the work of ci that came back.
#
# Game Mode must be on its automatic policy (gamepolicyctl game-mode set auto): forced on, it
# reads "on" all the time and the Studio would never run CI.
set -u
grace="${STOP_GRACE:-10}"
dir="/Library/Application Support/ci-runner"
gpc=/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl
work='Runner\.|xcodebuild|SWBBuildService|CoreSimulator|launchd_sim|Simulator'
log() { echo "$(date '+%F %T') $*"; }

daemons() { # "system/<label> <plist>" for every walled-off instance
    for plist in /Library/LaunchDaemons/de.iphoneblog.ci-runner.plist /Library/LaunchDaemons/de.iphoneblog.ci-runner-[0-9]*.plist; do
        [ -f "$plist" ] && echo "system/$(basename "$plist" .plist) $plist"
    done
    return 0
}
game_on() { # "Game mode is on." Anything else, a missing Xcode included, counts as off.
    # On a helper Mac (setup.sh --helper writes xcode-version) the pause of helper.sh, the hold
    # file, counts as Game Mode too.
    if [ -f "$dir/xcode-version" ] && [ -e /Users/Shared/ci-runner-hold ]; then return 0; fi
    "$gpc" game-mode status 2>/dev/null | head -1 | tr -d '\033' | grep -Eq '^Game mode is (\[[0-9;]*m)?on'
}
loaded() { # true while any instance is loaded
    daemons | while read -r target plist; do
        launchctl print "$target" >/dev/null 2>&1 && echo yes
    done | grep -q yes
}
stop_all() { # every loaded instance in parallel, then every process of ci
    daemons | while read -r target plist; do
        if launchctl print "$target" >/dev/null 2>&1; then
            launchctl bootout "$target" 2>/dev/null &
        fi
    done
    waited=0
    while pgrep -u ci -f 'Runner\.(Listener|Worker)' >/dev/null 2>&1 && [ "$waited" -lt "$grace" ]; do
        sleep 1; waited=$((waited + 1))
    done
    pkill -KILL -u ci 2>/dev/null || true
    wait
}

stopped=no
[ -f "$dir/game-stopped" ] && stopped=yes
while :; do
    if game_on; then
        if [ "$stopped" = no ]; then
            log "Game Mode on: stopping the runners"
            touch "$dir/game-stopped"
            stopped=yes
            stop_all
            log "Game Mode on: runners stopped, ci's processes killed"
        elif loaded || pgrep -u ci -f "$work" >/dev/null 2>&1; then
            stop_all
            log "Game Mode on: stopped what had started again"
        fi
    else
        if [ "$stopped" = yes ]; then
            log "Game Mode off: starting the runners"
            rm -f "$dir/game-stopped"
            stopped=no
        fi
        if [ -f "$dir/xcode-ready" ]; then
            daemons | while read -r target plist; do
                if ! launchctl print "$target" >/dev/null 2>&1; then
                    launchctl bootstrap system "$plist" && log "$target started"
                fi
            done
        fi
    fi
    sleep 1
done
