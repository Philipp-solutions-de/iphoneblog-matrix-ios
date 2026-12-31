#!/bin/sh
# A Mac that somebody uses works for CI only while nobody does (docs/mac-runner.md, "A Mac in
# use"). Runs as root from the LaunchDaemon de.iphoneblog.ci-runner.studio, always, on the Mac
# Studio and on helper Macs; never on the MacBook Pro, where CI also runs beside its owner's work.
# Decided 2026-12-30: "we need it to be a low prio and only when they are not at use".
#
# In use means one of:
#   - the last input at keyboard or mouse is less than 10 minutes ago (IDLE_FOR). Only that number
#     of seconds is read (ioreg, HIDIdleTime); it is never logged, kept or sent.
#   - a game is open, also without input: macOS Game Mode is on, or an app runs that calls itself a
#     game (LSApplicationCategoryType), or lies in Steam's folder of games, or is a Windows program
#     other than Windows' and Steam's own (CrossOver). Then 10 more minutes after it closed.
#     Game Mode is only read, never switched.
#   - on a helper Mac, the pause of `ci-helfer pause`.
# In doubt (no answer from ioreg or ps) the Mac is in use.
#
# Checks every second, every 5 while somebody is there (the apps every 10):
# - Somebody comes: every instance stops at once, and nothing can start one meanwhile. launchd
#   sends each runner SIGTERM; it cancels its job and reports "The runner has received a shutdown
#   signal", so the job fails at once instead of hanging, and GitHub sees the runner offline.
#   Whatever of the user ci is left after STOP_GRACE seconds (the build, the simulators,
#   CoreSimulator) gets SIGKILL. The job starts again from the beginning on the next free Mac
#   (requeue.yml). Stopped, not frozen: a frozen build keeps its memory.
# - Nobody there: every instance runs, once Xcode is ready. On a laptop the power switch starts them.
#
#   studio-switch.sh            the daemon
#   studio-switch.sh check      prints "busy" or "free", changes nothing (no root needed)
#   sudo sh studio-switch.sh install    puts this file in place and starts it; keeps the version it
#                                       replaces. Runner, labels, registration stay as they are.
#   sudo sh studio-switch.sh undo       back to the version before, or to none
#
# Its log says "busy" and "free", nothing else about anybody. Game Mode must be on its automatic
# policy (gamepolicyctl game-mode set auto): forced on, it reads "on" all the time.
# Tests with fake system tools: test-studio-switch.sh. It sets SWITCH_DIR, SWITCH_DAEMONS,
# SWITCH_GATE, SWITCH_HOLD, GPC, IDLE_FOR, POLL, BUSY_POLL and STOP_GRACE.
set -u
grace="${STOP_GRACE:-10}"
idle_for="${IDLE_FOR:-600}"
poll="${POLL:-1}" busy_poll="${BUSY_POLL:-5}"
dir="${SWITCH_DIR:-/Library/Application Support/ci-runner}"
daemon_dir="${SWITCH_DAEMONS:-/Library/LaunchDaemons}"
hold="${SWITCH_HOLD:-/Users/Shared/ci-runner-hold}"
gate="${SWITCH_GATE:-/Users/Shared/cpu-gate/state}"
gpc="${GPC:-/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl}"
me=de.iphoneblog.ci-runner.studio
plist="$daemon_dir/$me.plist"
script="$dir/studio-switch.sh"
work='Runner\.|xcodebuild|SWBBuildService|CoreSimulator|launchd_sim|Simulator'
log() { echo "$(date '+%F %T') $*"; }

daemons() { # "system/<label> <plist>" for every walled-off instance
    for p in "$daemon_dir"/de.iphoneblog.ci-runner.plist "$daemon_dir"/de.iphoneblog.ci-runner-[0-9]*.plist; do
        [ -f "$p" ] && echo "system/$(basename "$p" .plist) $p"
    done
    return 0
}
battery() { pmset -g batt 2>/dev/null | grep -q InternalBattery; }

# ---- is somebody using this Mac? ----
game_mode() { # "Game mode is on." Anything else, a missing Xcode included, counts as off.
    "$gpc" game-mode status 2>/dev/null | head -1 | tr -d '\033' | grep -Eq '^Game mode is (\[[0-9;]*m)?on'
}
# Apps already looked up, one per line, so each one's Info.plist is read once.
games="" others=""
app_is_game() { # bundle
    case "
$games" in *"
$1
"*) return 0 ;; esac
    case "
$others" in *"
$1
"*) return 1 ;; esac
    case "$(plutil -extract LSApplicationCategoryType raw -o - "$1/Contents/Info.plist" 2>/dev/null)" in
    public.app-category.*games) games="$games$1
"; return 0 ;;
    esac
    others="$others$1
"
    return 1
}
game_app() {
    comms="$(ps -axo comm= 2>/dev/null)"
    [ -n "$comms" ] || return 0
    # A Windows program shows its Windows path first in its command line.
    ps -axo args= 2>/dev/null | grep -E '^[A-Za-z]:\\' | grep -viE '^[a-z]:\\windows\\' |
        awk '{ l = tolower($0) } l ~ /\\steam\\/ && l !~ /\\steamapps\\common\\/ { next } { found = 1 } END { exit !found }' && return 0
    printf '%s\n' "$comms" | grep -q '/steamapps/common/' && return 0
    # The app a program belongs to, and the one that one lies in (a game's launcher).
    apps="$(printf '%s\n' "$comms" | grep -vE '^/(System|usr|Library)/' |
        awk '{ i = index($0, ".app/Contents/"); if (!i) next
               print substr($0, 1, i + 3)
               s = $0; if (sub(/\.app\/Contents\/MacOS\/[^\/]*$/, ".app", s)) print s }' | sort -u)"
    while IFS= read -r app; do
        [ -n "$app" ] && app_is_game "$app" && return 0
    done <<EOF
$apps
EOF
    return 1
}
idle_seconds() {
    ioreg -r -d 1 -c IOHIDSystem 2>/dev/null | awk '/"HIDIdleTime" =/ { printf "%d", $NF / 1000000000; exit }'
}
last_game=0 looked=0 app_open=no
in_use() {
    [ -f "$dir/xcode-version" ] && [ -e "$hold" ] && return 0
    now="$(date +%s)"
    if [ $((now - looked)) -ge 10 ]; then
        looked="$now" app_open=no
        game_app && app_open=yes
    fi
    if [ "$app_open" = yes ] || game_mode; then last_game="$now"; return 0; fi
    [ $((now - last_game)) -lt "$idle_for" ] && return 0
    idle="$(idle_seconds)"
    case "$idle" in ''|*[!0-9]*) return 0 ;; esac
    [ "$idle" -lt "$idle_for" ]
}

# ---- stop and start ----
# While somebody is there nothing may start a runner, not even for a second: it would take a job
# at once. On a desktop launchd refuses a disabled service, whoever asks (xcode-upkeep.sh, a
# restart). On a laptop the power switch starts them, and it obeys the CPU gate's file.
blocked=""
block() {
    if battery; then
        mkdir -p "$(dirname "$gate")" && printf 'closed\nin-use\n' > "$gate"
    else
        # Kept in a variable: remove.sh deletes the plists before this switch ends.
        blocked="$(daemons | cut -d' ' -f1)"
        for target in $blocked; do launchctl disable "$target" 2>/dev/null; done
    fi
}
unblock() {
    if [ -f "$gate" ] && [ "$(sed -n 2p "$gate")" = in-use ]; then rm -f "$gate"; fi
    for target in $blocked $(daemons | cut -d' ' -f1); do launchctl enable "$target" 2>/dev/null; done
    blocked=""
}
loaded() { # true while any instance is loaded
    daemons | while read -r target _; do
        launchctl print "$target" >/dev/null 2>&1 && echo yes
    done | grep -q yes
}
stop_all() { # every loaded instance in parallel, then every process of ci
    for target in $(daemons | cut -d' ' -f1); do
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

run() {
    stopped=no
    if [ -f "$dir/game-stopped" ]; then stopped=yes; block; fi
    # Without the switch nobody would ever allow the runners again.
    trap 'unblock; exit 0' TERM INT
    while :; do
        if in_use; then
            if [ "$stopped" = no ]; then
                log "busy: stopping the runners"
                touch "$dir/game-stopped"
                stopped=yes
                block
                stop_all
                log "busy: runners stopped, ci's processes killed"
            elif loaded || pgrep -u ci -f "$work" >/dev/null 2>&1; then
                block
                stop_all
                log "busy: stopped what had started again"
            fi
        else
            if [ "$stopped" = yes ]; then
                log "free: starting the runners"
                rm -f "$dir/game-stopped"
                stopped=no
                unblock
            fi
            if [ -f "$dir/xcode-ready" ] && ! battery; then
                daemons | while read -r target p; do
                    if ! launchctl print "$target" >/dev/null 2>&1; then
                        launchctl enable "$target" 2>/dev/null
                        launchctl bootstrap system "$p" && log "$target started"
                    fi
                done
            fi
        fi
        if [ "$stopped" = yes ]; then sleep "$busy_poll"; else sleep "$poll"; fi
    done
}

# ---- install and undo ----
start_daemon() {
    launchctl bootout "system/$me" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        launchctl print "system/$me" >/dev/null 2>&1 || break
        sleep 1
    done
    launchctl bootstrap system "$plist" || { sleep 5; launchctl bootstrap system "$plist"; }
}
need_root() {
    [ "$(id -u)" = 0 ] || { echo "Bitte mit sudo ausführen." >&2; exit 1; }
}
install_switch() {
    need_root
    [ -f "$daemon_dir/de.iphoneblog.ci-runner.plist" ] || { echo "Auf diesem Mac ist kein Runner eingerichtet." >&2; exit 1; }
    if battery && [ ! -f "$dir/xcode-version" ]; then
        echo "Dieses MacBook behält seine Regeln (docs/mac-runner.md); nichts geändert." >&2; exit 1
    fi
    # Only the first time: a second install must not take this version for the one before.
    if [ ! -f "$dir/studio-switch.before" ] && [ ! -f "$dir/studio-switch.none-before" ]; then
        if [ -f "$script" ] && [ -f "$plist" ]; then cp -p "$script" "$dir/studio-switch.before"
        else touch "$dir/studio-switch.none-before"; fi
    fi
    cp "$0" "$script.new" && chmod 755 "$script.new" && mv "$script.new" "$script" || exit 1
    if [ ! -f "$plist" ]; then
        cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$me</string>
  <key>ProgramArguments</key><array><string>$script</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/ci-runner-studio.log</string>
  <key>StandardErrorPath</key><string>/var/log/ci-runner-studio.log</string>
</dict></plist>
EOF
        chmod 644 "$plist"
    fi
    start_daemon || { echo "Der Schalter startet nicht." >&2; exit 1; }
    echo "Fertig. Dieser Mac hilft nur noch, wenn ihn 10 Minuten niemand benutzt hat und kein Spiel offen ist."
}
undo_switch() {
    need_root
    if [ -f "$dir/studio-switch.before" ]; then
        mv "$dir/studio-switch.before" "$script"
        start_daemon || { echo "Der frühere Schalter startet nicht." >&2; exit 1; }
    elif [ -f "$dir/studio-switch.none-before" ]; then
        launchctl bootout "system/$me" 2>/dev/null
        rm -f "$plist" "$script" "$dir/studio-switch.none-before" "$dir/game-stopped"
        # Nobody else starts a desktop's runner before the next restart.
        battery || daemons | while read -r target p; do
            launchctl enable "$target" 2>/dev/null
            launchctl print "$target" >/dev/null 2>&1 || launchctl bootstrap system "$p"
        done
    else
        echo "Hier gibt es nichts zurückzunehmen." >&2; exit 1
    fi
    echo "Zurückgenommen: Es gilt wieder die Regel von vorher."
}

case "${1:-}" in
"") run ;;
check) if in_use; then echo busy; else echo free; fi ;;
install) install_switch ;;
undo) undo_switch ;;
*) echo "usage: $0 [check|install|undo]" >&2; exit 2 ;;
esac
