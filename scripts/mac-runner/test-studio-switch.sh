#!/usr/bin/env bash
# Tests for studio-switch.sh: "busy", "free", "a game is open" and "somebody comes in the middle of
# a job", with fake system tools and a fake runner, so they run on Linux, need no root and touch
# nothing real. Run in build.yml's "Pick a runner" and by hand:
# scripts/mac-runner/test-studio-switch.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
bin="$tmp/bin" dir="$tmp/support" daemons="$tmp/daemons" state="$tmp/state"
mkdir -p "$bin" "$dir" "$daemons" "$state/disabled"
switch=""
cleanup() {
    [[ -z "$switch" ]] || kill "$switch" 2>/dev/null
    [[ ! -s "$state/runner" ]] || kill -9 "$(cat "$state/runner")" 2>/dev/null
    [[ ! -s "$state/build" ]] || kill -9 "$(cat "$state/build")" 2>/dev/null
    rm -rf "$tmp"
}
trap cleanup EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
is() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1: want $3, got $2"; fi; }
within() { # seconds, description, command…
    local s="$1" what="$2" end; shift 2
    end=$((SECONDS + s))
    while (( SECONDS <= end )); do if "$@"; then ok "$what"; return; fi; sleep 0.2; done
    bad "$what (not within $s s)"
}

# ---- the fake Mac: its state is files in $state ----
fake() { printf '#!/bin/sh\nstate="%s"\n%s\n' "$state" "$2" > "$bin/$1"; chmod +x "$bin/$1"; }
idle() { echo "$1" > "$state/idle"; }              # seconds since the last input; "none": no answer
programs() { printf '%s\n' "$@" > "$state/programs"; }
# shellcheck disable=SC2016 # the fakes expand these themselves
{
fake ioreg 'i="$(cat "$state/idle")"; [ "$i" = none ] || echo "      \"HIDIdleTime\" = ${i}000000001"'
fake ps 'cat "$state/programs"'
fake gamepolicyctl 'echo "Game mode is $(cat "$state/gamemode")."'
fake pmset 'if [ -f "$state/battery" ]; then echo " -InternalBattery-0 80%"; else echo "Now drawing from AC Power"; fi'
fake plutil 'for a in "$@"; do case "$a" in */Chess*.app/*) echo public.app-category.board-games; exit 0 ;; */Notes.app/*) echo public.app-category.productivity; exit 0 ;; esac; done; echo "no value"; exit 1'
fake id 'echo 0'
fake launchctl 'l="${2##*/}"
case "$1" in
print) if [ "$l" = de.iphoneblog.ci-runner.studio ]; then [ -f "$state/switch-loaded" ]; else [ -s "$state/runner" ]; fi ;;
disable) touch "$state/disabled/$l" ;;
enable) rm -f "$state/disabled/$l" ;;
bootout) if [ "$l" = de.iphoneblog.ci-runner.studio ]; then rm -f "$state/switch-loaded"
         elif [ -s "$state/runner" ]; then kill "$(cat "$state/runner")"; : > "$state/runner"; echo "$(date +%s)" >> "$state/stops"; fi ;;
bootstrap) l="$(basename "$3" .plist)"
    [ ! -f "$state/disabled/$l" ] || { echo "service is disabled" >&2; exit 5; }
    if [ "$l" = de.iphoneblog.ci-runner.studio ]; then touch "$state/switch-loaded"
    else "$state/fake-runner" >/dev/null 2>&1 & fi ;;
esac'
# ci has two processes: the runner, and a build that ignores a polite request to stop.
fake pgrep 'case "$*" in
*Runner*Listener*) p="$(cat "$state/listener" 2>/dev/null)" ;;
*) p="$(cat "$state/build" 2>/dev/null)" ;; esac
[ -n "$p" ] && kill -0 "$p" 2>/dev/null'
fake pkill 'for f in listener build; do p="$(cat "$state/$f" 2>/dev/null)"; [ -z "$p" ] || kill -KILL "$p" 2>/dev/null; done; exit 0'
}
cat > "$state/fake-runner" <<E2
#!/bin/bash
# Reports its job as dropped when it is asked to stop, as the real runner does.
trap 'echo "The runner has received a shutdown signal" >> "$state/reported"; exit 0' TERM
echo \$\$ > "$state/runner"; echo \$\$ > "$state/listener"
bash -c 'trap "" TERM; echo \$\$ > "$state/build"; while :; do sleep 0.2; done' &
while :; do sleep 0.1; done
E2
chmod +x "$state/fake-runner"
echo plist > "$daemons/de.iphoneblog.ci-runner.plist"
: > "$state/runner"; : > "$state/reported"; : > "$state/stops"
echo off > "$state/gamemode"; programs /sbin/launchd /Applications/Notes.app/Contents/MacOS/Notes
touch "$dir/xcode-ready"
sw() { env PATH="$bin:$PATH" SWITCH_DIR="$dir" SWITCH_DAEMONS="$daemons" SWITCH_GATE="$tmp/gate/state" SWITCH_HOLD="$tmp/hold" \
    GPC="$bin/gamepolicyctl" POLL=0.2 BUSY_POLL=0.2 STOP_GRACE=2 "${env_[@]}" "${TEST_SH:-sh}" "$here/studio-switch.sh" "$@"; }
env_=(X=)

# ---- busy or free ----
idle 5;    is "input 5 seconds ago"                       "$(sw check)" busy
idle 599;  is "input 599 seconds ago"                     "$(sw check)" busy
idle 600;  is "10 minutes without input, no game"         "$(sw check)" free
idle none; is "no answer about the input"                 "$(sw check)" busy
idle 9000
: > "$state/programs"; is "no answer about the programs"  "$(sw check)" busy
echo on > "$state/gamemode"; programs /sbin/launchd
is "Game Mode on, no input"                               "$(sw check)" busy
printf '\033[0;32mon\033[0;0m' > "$state/gamemode"; is "Game Mode on, in colour" "$(sw check)" busy
echo off > "$state/gamemode"
game() { programs /sbin/launchd "$2"; is "$1" "$(sw check)" "$3"; }
game "an app that calls itself a game"   "/Applications/Chess 2.app/Contents/MacOS/Chess" busy
game "a game inside its launcher's app"  "/Volumes/Disk/Launcher.app/Contents/Game/Chess.app/Contents/MacOS/Chess" busy
game "a game's helper program"           "/Volumes/Disk/Chess.app/Contents/Frameworks/Helper (GPU).app/Contents/MacOS/Helper (GPU)" busy
game "a game in Steam's folder"          "/Volumes/Disk/steamapps/common/Some Game/game_osx" busy
game "a Windows game from Steam"         'C:\Program Files (x86)\Steam\steamapps\common\Some Game\game.exe -x' busy
game "a Windows game of its own"         'D:\Games\game.exe' busy
game "Steam for Windows alone"           'C:\Program Files (x86)\Steam\steam.exe -silent' free
game "Windows' own services"             'C:\windows\system32\services.exe' free
game "another app"                       "/Applications/Notes.app/Contents/MacOS/Notes" free
touch "$tmp/hold"; is "the pause file on our own Mac" "$(sw check)" free
echo 27.3 > "$dir/xcode-version"; is "the pause file on a helper Mac" "$(sw check)" busy
rm -f "$tmp/hold" "$dir/xcode-version"

# ---- the daemon ----
running() { [[ -s "$state/runner" ]] && kill -0 "$(cat "$state/runner")" 2>/dev/null; }
gone() { ! running && ! kill -0 "$(cat "$state/listener")" 2>/dev/null && ! kill -0 "$(cat "$state/build")" 2>/dev/null; }
disabled() { [[ -f "$state/disabled/de.iphoneblog.ci-runner" ]]; }
start() { sw >> "$tmp/log" 2>&1 & switch=$!; }
stop() { pkill -P "$switch" sh 2>/dev/null; kill "$switch" 2>/dev/null; wait "$switch" 2>/dev/null; switch=""; }

env_=(IDLE_FOR=3)
idle 100; start
within 5 "nobody there: the runner starts" running
idle 0; began=$SECONDS
within 6 "somebody comes in the middle of a job: runner and build are gone" gone
(( SECONDS - began <= 6 )) && ok "that took $((SECONDS - began)) s"
is "the runner could still report its job as dropped" "$(cat "$state/reported")" "The runner has received a shutdown signal"
within 2 "meanwhile launchd refuses to start it" disabled
sleep 1.5; gone && ok "it stays off while somebody is there" || bad "it stays off while somebody is there"
# Something else starts it all the same.
rm -f "$state/disabled/de.iphoneblog.ci-runner"; "$state/fake-runner" & sleep 0.5
within 6 "a runner started by something else stops again" gone
idle 100
within 6 "quiet again: it starts by itself" running
disabled && bad "and is allowed again" || ok "and is allowed again"
# A game without any input.
sleep 0.5; programs /sbin/launchd 'D:\Games\game.exe'
within 14 "a game opens, no input: runner and build are gone" gone
programs /sbin/launchd; 
within 16 "some time after the game closed it starts again" running
# The switch ends (undo, removal) while somebody is there.
idle 0; within 6 "stopped again" gone
kill "$(pgrep -P "$switch" | head -1)" 2>/dev/null
within 5 "the switch ends: nothing stays forbidden" eval '! disabled'
stop
is "the log says busy and free, no numbers and no names" \
   "$(sed -E 's/^[0-9-]+ [0-9:]+ //' "$tmp/log" | grep -vE "^(busy: (stopping the runners|runners stopped, ci's processes killed|stopped what had started again)|free: starting the runners|system/de.iphoneblog.ci-runner started)$")" ""

# ---- a laptop: the power switch starts the runners, the gate's file holds it back ----
rm -f "$dir/game-stopped"; touch "$state/battery"; echo 27.3 > "$dir/xcode-version"
idle 0; start
within 4 "a laptop in use: the gate is closed" test -f "$tmp/gate/state"
idle 100
within 8 "free: the gate is gone" eval '! test -f "$tmp/gate/state"'
sleep 1; running && bad "the switch itself starts nothing there" || ok "the switch itself starts nothing there"
stop

# ---- install and undo ----
env_=(X=)
plist="$daemons/de.iphoneblog.ci-runner.studio.plist"
sw install >/dev/null && [[ -f "$plist" && -f "$state/switch-loaded" ]] && cmp -s "$here/studio-switch.sh" "$dir/studio-switch.sh" &&
    ok "install on a Mac without a switch" || bad "install on a Mac without a switch"
sw install >/dev/null; sw undo >/dev/null && [[ ! -f "$plist" && ! -f "$dir/studio-switch.sh" && ! -f "$state/switch-loaded" ]] &&
    ok "undo, also after a second install: no switch" || bad "undo, also after a second install: no switch"
rm -f "$state/battery" "$dir/xcode-version"
echo "the version before" > "$dir/studio-switch.sh"; echo plist > "$plist"
sw install >/dev/null; sw install >/dev/null; sw undo >/dev/null
is "undo brings the version before back" "$(cat "$dir/studio-switch.sh")" "the version before"
[[ -f "$state/switch-loaded" ]] && ok "and starts it" || bad "and starts it"
sw undo >/dev/null 2>&1 && bad "a second undo changes nothing" || ok "a second undo changes nothing"
touch "$state/battery"
sw install >/dev/null 2>&1 && bad "our own MacBook keeps its rules" || ok "our own MacBook keeps its rules"

(( fails == 0 )) || { echo "$fails failed"; sed 's/^/    /' "$tmp/log"; exit 1; }
echo "all passed"
