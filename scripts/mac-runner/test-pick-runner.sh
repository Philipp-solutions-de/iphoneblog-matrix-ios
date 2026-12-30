#!/usr/bin/env bash
# Tests for pick-runner.sh, with the runner API's answer from a file. Runs in the job
# "Pick a runner" before the pick itself, and by hand: scripts/mac-runner/test-pick-runner.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# runners <file> <name:status:busy>… → the API's answer
runners() {
    local file="$1"; shift
    local items="" n s b r
    for r in "$@"; do
        IFS=: read -r n s b <<<"$r"
        items="${items:+$items,}{\"name\":\"$n\",\"status\":\"$s\",\"busy\":$b}"
    done
    printf '{"runners":[%s]}' "$items" > "$tmp/$file"
}
runners idle.json        mac-studio:online:false
runners busy.json        mac-studio:online:true
runners offline.json     mac-studio:offline:false
runners none.json
runners one-busy.json    mac-studio:online:false mac-studio-2:online:true
runners one-off.json     mac-studio:offline:false mac-studio-2:online:false
runners other.json       other:online:false
runners both-idle.json   mbp:online:false mbp-2:online:false mac-studio:online:false
runners mbp-busy.json    mbp:online:false mbp-2:online:true mac-studio:online:false
runners mbp-full.json    mbp:online:true mbp-2:online:true mac-studio:online:false mac-studio-2:online:false
runners mbp-off.json     mbp:offline:false mbp-2:offline:false mac-studio:online:false
runners mbp-only.json    mbp:online:false
runners both-off.json    mbp:offline:false mac-studio:offline:false
runners both-busy.json   mbp:online:true mac-studio:online:true
runners studio-busy.json mbp:offline:false mac-studio:online:true
runners studio-off.json  mbp:online:false mbp-2:online:false mac-studio:offline:false
runners busy-off.json    mbp:online:false mbp-2:online:true mac-studio:offline:false
runners prefix.json      mbpx:online:false mac-studio-old:online:false
runners helper-idle.json mbp:online:false mbp-2:online:false mac-studio:online:false helper-a1b2c3:online:false
runners helper-busy.json mbp:online:false mbp-2:online:false mac-studio:online:false helper-a1b2c3:online:true
runners helper-off.json  mbp:online:false mac-studio:online:false helper-a1b2c3:offline:false
runners helper-fake.json mbp:online:false mac-studio:online:false helperx:online:false helper-zzzzzz:online:false
fails=0
mbp='["self-hosted","mbp"]' studio='["self-hosted","mac-studio"]' any='["self-hosted","macOS"]' gh='"xcode-27"'
testflight() { # expected testflight runs-on, description, env...
    local on="$1" what="$2"; shift 2
    local out
    out="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios "$@" \
        "$here/pick-runner.sh" 2>/dev/null)"
    if grep -qxF "testflight=$on" <<<"$out"; then
        echo "ok   testflight: $what"
    else
        echo "FAIL testflight: $what: want $on, got $(tr '\n' ' ' <<<"$out")"; fails=$((fails + 1))
    fi
}
check() { # expected where, expected runs-on, description, env...
    local where="$1" on="$2" what="$3"; shift 3
    local out
    out="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios "$@" \
        "$here/pick-runner.sh" 2>/dev/null)"
    if grep -qx "where=$where" <<<"$out" && grep -qxF "runs-on=$on" <<<"$out"; then
        echo "ok   $what"
    else
        echo "FAIL $what: want $where $on, got $(tr '\n' ' ' <<<"$out")"; fails=$((fails + 1))
    fi
}
shards() { # expected runs-on of shards 1-4, description, env...
    local want="$1" what="$2"; shift 2
    local out got
    out="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios "$@" \
        "$here/pick-runner.sh" shards 2>/dev/null)"
    # Both outputs together, in shard order: our matrix and the helper's shard.
    local both
    both="$( { sed -n 's/^matrix=//p' <<<"$out" | jq -c '.include[]'; sed -n 's/^helper=//p' <<<"$out" | jq -c '.include[]?'; } | jq -sc 'sort_by(.shard)' 2>/dev/null || true)"
    got="$(jq -c '[.[] | .["runs-on"]]' <<<"$both" 2>/dev/null || true)"
    local numbers="${SHARD_NUMBERS:-[1,2,3,4]}"
    # The helper label is never in the main matrix: that job may cancel runs.
    if sed -n 's/^matrix=//p' <<<"$out" | grep -q helper; then
        echo "FAIL shards: $what: the helper label is in the main matrix"; fails=$((fails + 1)); return
    fi
    if [[ "$got" == "$want" ]] && [[ "$(jq -c '[.[].shard]' <<<"$both")" == "$numbers" ]]; then
        echo "ok   shards: $what"
    else
        echo "FAIL shards: $what: want $want, got $got"; fails=$((fails + 1))
    fi
}
own=HEAD_REPO=Philipp-solutions-de/iphoneblog-matrix-ios
check mac    "$any" "push to main, Studio idle, no MBP"      EVENT_NAME=push RUNNERS_JSON="$tmp/idle.json"
check mac    "$any" "own pull request, Studio idle"          EVENT_NAME=pull_request $own RUNNERS_JSON="$tmp/idle.json"
check mac    "$any" "hand run, Studio idle"                  EVENT_NAME=workflow_dispatch RUNNERS_JSON="$tmp/idle.json"
check hosted "$gh"  "fork pull request, Macs idle"           EVENT_NAME=pull_request HEAD_REPO=someone/iphoneblog-matrix-ios RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh"  "pull request without a head repo"       EVENT_NAME=pull_request RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh"  "pull_request_target"                    EVENT_NAME=pull_request_target $own RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh"  "weekly schedule"                        EVENT_NAME=schedule RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh"  "MAC_RUNNER=off"                         EVENT_NAME=push MAC_RUNNER=off RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh"  "Studio offline, no MBP"                 EVENT_NAME=push RUNNERS_JSON="$tmp/offline.json"
check hosted "$gh"  "no Mac registered"                      EVENT_NAME=push RUNNERS_JSON="$tmp/none.json"
check mac    "$any" "Studio busy: the run waits there"       EVENT_NAME=push RUNNERS_JSON="$tmp/busy.json"
check hosted "$gh"  "only other runners registered"          EVENT_NAME=push RUNNERS_JSON="$tmp/other.json"
check hosted "$gh"  "names that only start like a Mac's"     EVENT_NAME=push RUNNERS_JSON="$tmp/prefix.json"
check mac    "$mbp" "both idle: the build on the MBP"        EVENT_NAME=push RUNNERS_JSON="$tmp/both-idle.json"
check mac    "$mbp" "MBP one of two free: the MBP"           EVENT_NAME=push RUNNERS_JSON="$tmp/mbp-busy.json"
check mac    "$any" "MBP full: first free anywhere"          EVENT_NAME=push RUNNERS_JSON="$tmp/mbp-full.json"
check mac    "$any" "MBP offline, Studio online"             EVENT_NAME=push RUNNERS_JSON="$tmp/mbp-off.json"
check mac    "$mbp" "only the MacBook Pro registered"        EVENT_NAME=push RUNNERS_JSON="$tmp/mbp-only.json"
check hosted "$gh"  "both Macs offline"                      EVENT_NAME=push RUNNERS_JSON="$tmp/both-off.json"
check mac    "$any" "both Macs busy: the run waits there"    EVENT_NAME=push RUNNERS_JSON="$tmp/both-busy.json"
check hosted "$gh"  "no status token"                        EVENT_NAME=push
check hosted "$gh"  "API error"                              EVENT_NAME=push STATUS_TOKEN=bad RUNNERS_JSON=
testflight "$gh"  "MBP idle, TESTFLIGHT_ON_MAC unset" EVENT_NAME=push RUNNERS_JSON="$tmp/both-idle.json"
testflight "$mbp" "MBP idle"                    EVENT_NAME=push TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/both-idle.json"
testflight "$mbp" "MBP busy: waits there"       EVENT_NAME=push TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/mbp-full.json"
testflight "$gh"  "MBP offline, Studio online"  EVENT_NAME=push TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/mbp-off.json"
testflight "$gh"  "Studio only"                 EVENT_NAME=push RUNNERS_JSON="$tmp/idle.json"
testflight "$gh"  "MAC_RUNNER=off"              EVENT_NAME=push MAC_RUNNER=off RUNNERS_JSON="$tmp/both-idle.json"
testflight "$gh"  "no status token"             EVENT_NAME=push
testflight "$gh"  "API error"                   EVENT_NAME=push STATUS_TOKEN=bad RUNNERS_JSON=
upload() { # expected testflight runs-on, description, env...
    local on="$1" what="$2"; shift 2
    local out
    out="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios "$@" "$here/pick-runner.sh" upload 2>/dev/null)"
    if [[ "$out" == "testflight=$on" ]]; then echo "ok   upload: $what"
    else echo "FAIL upload: $what: want $on, got $(tr '\n' ' ' <<<"$out")"; fails=$((fails + 1)); fi
}
upload "$mbp" "MBP idle: the MacBook Pro first"            TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/both-idle.json"
upload "$mbp" "one MBP instance busy, one free: there"     TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/mbp-busy.json"
upload "$gh"  "both MBP instances busy, Studio idle: GitHub's Mac, never the Studio" TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/mbp-full.json"
upload "$gh"  "MBP offline: GitHub's Mac"                  TESTFLIGHT_ON_MAC=on RUNNERS_JSON="$tmp/mbp-off.json"
upload "$gh"  "TESTFLIGHT_ON_MAC unset: GitHub's Mac"      RUNNERS_JSON="$tmp/both-idle.json"
upload "$gh"  "no status token: GitHub's Mac"              TESTFLIGHT_ON_MAC=on
upload "$gh"  "API error: GitHub's Mac"                    TESTFLIGHT_ON_MAC=on STATUS_TOKEN=bad RUNNERS_JSON=
testflight "$gh"  "both Macs offline"           EVENT_NAME=push RUNNERS_JSON="$tmp/both-off.json"
shards "[$gh,$gh,$gh,$gh]"     "hosted run"               WHERE=hosted RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$studio,$any,$any]"  "both Macs idle"           WHERE=mac RUNNERS_JSON="$tmp/both-idle.json"
shards "[$studio,$any,$any,$any]"  "MBP one busy: its slot is taken" WHERE=mac RUNNERS_JSON="$tmp/mbp-busy.json"
shards "[$studio,$any,$any,$any]"  "MBP full, Studio idle"    WHERE=mac RUNNERS_JSON="$tmp/mbp-full.json"
shards "[$studio,$any,$any,$any]"  "MBP offline, Studio idle" WHERE=mac RUNNERS_JSON="$tmp/mbp-off.json"
shards "[$mbp,$any,$any,$any]"     "MBP idle, no Studio"      WHERE=mac RUNNERS_JSON="$tmp/mbp-only.json"
shards "[$mbp,$any,$any,$any]"     "MBP idle, Studio offline (Game Mode)" WHERE=mac RUNNERS_JSON="$tmp/studio-off.json"
shards "[$any,$any,$any,$any]"     "both Macs busy"           WHERE=mac RUNNERS_JSON="$tmp/both-busy.json"
shards "[$any,$any,$any,$any]"     "API error"                WHERE=mac STATUS_TOKEN=bad RUNNERS_JSON=
shards "[$mbp,$studio,$any,$any]"  "full run as a list"       WHERE=mac SHARDS="[1, 2, 3, 4]" RUNNERS_JSON="$tmp/both-idle.json"
SHARD_NUMBERS="[1]" shards "[$mbp]"    "smoke, both idle"         WHERE=mac SHARDS="[1]" RUNNERS_JSON="$tmp/both-idle.json"
SHARD_NUMBERS="[1]" shards "[$studio]" "smoke, MBP one busy"      WHERE=mac SHARDS="[1]" RUNNERS_JSON="$tmp/mbp-busy.json"
SHARD_NUMBERS="[1]" shards "[$any]"    "smoke, MBP one busy, Studio offline" WHERE=mac SHARDS="[1]" RUNNERS_JSON="$tmp/busy-off.json"
SHARD_NUMBERS="[1]" shards "[$gh]"   "smoke, hosted"          WHERE=hosted SHARDS="[1]" RUNNERS_JSON="$tmp/both-idle.json"
helper='["helper"]'
shards "[$mbp,$studio,$any,$any]"    "helper idle, HELPER on: no whole shard (2026-12-29)"  WHERE=mac HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-idle.json"
shards "[$mbp,$studio,$any,$any]"    "helper idle, HELPER off: none"           WHERE=mac RUNNERS_JSON="$tmp/helper-idle.json"
shards "[$mbp,$studio,$any,$any]"    "push to main: never a helper"            WHERE=mac HELPER=on EVENT_NAME=push RUNNERS_JSON="$tmp/helper-idle.json"
shards "[$mbp,$studio,$any,$any]"    "nightly or hand run, helper idle: no whole shard" WHERE=mac HELPER=on EVENT_NAME=workflow_dispatch RUNNERS_JSON="$tmp/helper-idle.json"
shards "[$mbp,$studio,$any,$any]"    "the weekly run (schedule): never a helper" WHERE=mac HELPER=on EVENT_NAME=schedule RUNNERS_JSON="$tmp/helper-idle.json"
shards "[$mbp,$studio,$any,$any]"    "helper busy: none"                       WHERE=mac HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-busy.json"

# **MACS_PAUSED** (Thorsten's switch, 2026-12-28): a paused Mac takes no job, and nothing goes to
# the shared label, which would reach it too. Empty: as before (every check above).
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused: every shard to the MacBook Pro" WHERE=mac MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused, helper idle: still no whole shard to it" WHERE=mac MACS_PAUSED=mac-studio HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-idle.json"
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused, MBP busy: they wait for the MacBook Pro" WHERE=mac MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-busy.json"
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused, API error: still never the shared label" WHERE=mac MACS_PAUSED=mac-studio STATUS_TOKEN=bad RUNNERS_JSON=
shards "[$studio,$studio,$studio,$studio]" "MBP paused: every shard to the Mac Studio" WHERE=mac MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
shards "[$gh,$gh,$gh,$gh]"           "both paused: GitHub"                     WHERE=mac MACS_PAUSED="mbp,mac-studio" RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$studio,$any,$any]"    "MACS_PAUSED empty: as before"            WHERE=mac MACS_PAUSED= RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$studio,$any,$any]"    "an unknown Mac paused: as before"        WHERE=mac MACS_PAUSED=other RUNNERS_JSON="$tmp/both-idle.json"
SHARD_NUMBERS="[1]" shards "[$mbp]"  "smoke, Studio paused, MBP one busy: the MacBook Pro" WHERE=mac SHARDS="[1]" MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/mbp-busy.json"
ours() { # expected `ours` (the fallback of a helper's shard), description, env...
    local want="$1" what="$2"; shift 2
    local got
    got="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios "$@" "$here/pick-runner.sh" shards 2>/dev/null | sed -n 's/^ours=//p')"
    if [[ "$got" == "$want" ]]; then echo "ok   ours: $what"
    else echo "FAIL ours: $what: want $want, got $got"; fails=$((fails + 1)); fi
}
ours "$any" "no pause: either Mac"            WHERE=mac RUNNERS_JSON="$tmp/both-idle.json"
ours "$mbp" "Studio paused: the MacBook Pro"  WHERE=mac MACS_PAUSED=mac-studio HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-idle.json"
check mac "$mbp" "build, Studio paused, MBP busy: waits for the MacBook Pro" EVENT_NAME=push MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/mbp-full.json"
check mac "$mbp" "build, Studio paused, MBP idle"                          EVENT_NAME=push MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
check mac "$studio" "build, MBP paused: the Mac Studio"                    EVENT_NAME=push MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh" "build, both paused: GitHub"                            EVENT_NAME=push MACS_PAUSED="mbp mac-studio" RUNNERS_JSON="$tmp/both-idle.json"
testflight "$mbp" "Studio paused: the beta stays on the MacBook Pro"       EVENT_NAME=push TESTFLIGHT_ON_MAC=on MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
testflight "$gh"  "MBP paused: the beta goes to GitHub, never the Studio"  EVENT_NAME=push TESTFLIGHT_ON_MAC=on MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
upload "$gh"  "MBP paused: GitHub's Mac"                                   TESTFLIGHT_ON_MAC=on MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
upload "$mbp" "Studio paused: the MacBook Pro"                             TESTFLIGHT_ON_MAC=on MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$studio,$any,$any]"    "helper offline: none"                    WHERE=mac HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-off.json"
shards "[$mbp,$studio,$any,$any]"    "names not helper-<6 hex>: none"          WHERE=mac HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-fake.json"
shards "[$gh,$gh,$gh,$gh]"           "hosted run (forks, the weekly run): never a helper" WHERE=hosted HELPER=on EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-idle.json"
SHARD_NUMBERS="[1]" shards "[$mbp]"  "smoke run: never a helper"               WHERE=mac HELPER=on EVENT_NAME=pull_request SHARDS="[1]" RUNNERS_JSON="$tmp/helper-idle.json"
SHARD_NUMBERS="[1,2]" shards "[$mbp,$studio]" "two shards, helper idle: both on our Macs" WHERE=mac HELPER=on EVENT_NAME=pull_request SHARDS="[1, 2]" RUNNERS_JSON="$tmp/helper-idle.json"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
