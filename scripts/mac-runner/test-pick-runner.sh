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
    local both
    both="$(sed -n 's/^matrix=//p' <<<"$out" | jq -c '.include' 2>/dev/null || true)"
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
shards "[$mbp,$any,$any,$any]"  "both Macs idle"           WHERE=mac RUNNERS_JSON="$tmp/both-idle.json"
shards "[$any,$any,$any,$any]"  "MBP one busy: its slot is taken" WHERE=mac RUNNERS_JSON="$tmp/mbp-busy.json"
shards "[$any,$any,$any,$any]"  "MBP full, Studio idle"    WHERE=mac RUNNERS_JSON="$tmp/mbp-full.json"
shards "[$any,$any,$any,$any]"  "MBP offline, Studio idle" WHERE=mac RUNNERS_JSON="$tmp/mbp-off.json"
shards "[$mbp,$any,$any,$any]"     "MBP idle, no Studio"      WHERE=mac RUNNERS_JSON="$tmp/mbp-only.json"
shards "[$mbp,$any,$any,$any]"     "MBP idle, Studio in use (offline)" WHERE=mac RUNNERS_JSON="$tmp/studio-off.json"
shards "[$any,$any,$any,$any]"     "both Macs busy"           WHERE=mac RUNNERS_JSON="$tmp/both-busy.json"
shards "[$any,$any,$any,$any]"     "API error"                WHERE=mac STATUS_TOKEN=bad RUNNERS_JSON=
shards "[$mbp,$any,$any,$any]"  "full run as a list"       WHERE=mac SHARDS="[1, 2, 3, 4]" RUNNERS_JSON="$tmp/both-idle.json"
SHARD_NUMBERS="[1]" shards "[$mbp]"    "smoke, both idle"         WHERE=mac SHARDS="[1]" RUNNERS_JSON="$tmp/both-idle.json"
SHARD_NUMBERS="[1]" shards "[$any]" "smoke, MBP one busy"      WHERE=mac SHARDS="[1]" RUNNERS_JSON="$tmp/mbp-busy.json"
SHARD_NUMBERS="[1]" shards "[$any]"    "smoke, MBP one busy, Studio offline" WHERE=mac SHARDS="[1]" RUNNERS_JSON="$tmp/busy-off.json"
SHARD_NUMBERS="[1]" shards "[$gh]"   "smoke, hosted"          WHERE=hosted SHARDS="[1]" RUNNERS_JSON="$tmp/both-idle.json"
helper() { # expected `helper` (yes: an idle helper Mac takes unit tests), description, env...
    local want="$1" what="$2" got; shift 2
    got="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios "$@" "$here/pick-runner.sh" shards 2>/dev/null | sed -n 's/^helper=//p')"
    if [[ "$got" == "$want" ]]; then echo "ok   helper: $what"
    else echo "FAIL helper: $what: want '$want', got '$got'"; fails=$((fails + 1)); fi
}
idle="RUNNERS_JSON=$tmp/helper-idle.json"
helper yes "a pull request's full run"            WHERE=mac HELPER=on TESTS=full EVENT_NAME=pull_request "$idle"
helper yes "nightly or hand run"                  WHERE=mac HELPER=on TESTS=full EVENT_NAME=workflow_dispatch "$idle"
helper yes "named tests"                          WHERE=mac HELPER=on TESTS=only SHARDS="[1]" EVENT_NAME=workflow_dispatch "$idle"
helper yes "Studio paused"                        WHERE=mac HELPER=on TESTS=full MACS_PAUSED=mac-studio EVENT_NAME=pull_request "$idle"
helper ""  "a smoke run"                          WHERE=mac HELPER=on TESTS=smoke SHARDS="[1]" EVENT_NAME=pull_request "$idle"
helper ""  "the switch off"                       WHERE=mac TESTS=full EVENT_NAME=pull_request "$idle"
helper yes "a release tag"                        WHERE=mac HELPER=on TESTS=full EVENT_NAME=push "$idle"
helper ""  "a push to main is a smoke run"        WHERE=mac HELPER=on TESTS=smoke SHARDS="[1]" EVENT_NAME=push "$idle"
helper ""  "a release tag, helper busy"           WHERE=mac HELPER=on TESTS=full EVENT_NAME=push RUNNERS_JSON="$tmp/helper-busy.json"
helper ""  "the weekly run (schedule)"            WHERE=mac HELPER=on TESTS=full EVENT_NAME=schedule "$idle"
helper ""  "a hosted run (forks)"                 WHERE=hosted HELPER=on TESTS=full EVENT_NAME=pull_request "$idle"
helper ""  "helper busy"                          WHERE=mac HELPER=on TESTS=full EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-busy.json"
helper ""  "helper offline"                       WHERE=mac HELPER=on TESTS=full EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-off.json"
helper ""  "names not helper-<6 hex>"             WHERE=mac HELPER=on TESTS=full EVENT_NAME=pull_request RUNNERS_JSON="$tmp/helper-fake.json"
helper ""  "API error"                            WHERE=mac HELPER=on TESTS=full EVENT_NAME=pull_request STATUS_TOKEN=bad RUNNERS_JSON=
shards "[$mbp,$any,$any,$any]"    "a helper Mac takes no shard"             WHERE=mac HELPER=on TESTS=full EVENT_NAME=pull_request "$idle"

# **The core gate** (docs/releasing.md): one part, or two on two Macs that are both free now.
gate() { # expected "of runs-on…" as JSON, description, env...
    local want="$1" what="$2" out got; shift 2
    out="$(env -i PATH="$PATH" REPO=Philipp-solutions-de/iphoneblog-matrix-ios WHERE=mac TESTS=core "$@" "$here/pick-runner.sh" gate 2>/dev/null)"
    got="$(sed -n 's/^of=//p' <<<"$out") $(sed -n 's/^matrix=//p' <<<"$out" | jq -c '[.include[] | .["runs-on"]]') $(sed -n 's/^helper=//p' <<<"$out")"
    if [[ "${got% }" == "$want" ]]; then echo "ok   gate: $what"
    else echo "FAIL gate: $what: want '$want', got '$got'"; fails=$((fails + 1)); fi
}
gate "2 [$mbp,$studio]" "both Macs free: a part on each"             RUNNERS_JSON="$tmp/both-idle.json"
gate "1 [$mbp]"         "Studio paused: all on the MacBook Pro"      MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
gate "1 [$mbp]"         "Studio in use (offline)"                    RUNNERS_JSON="$tmp/studio-off.json"
gate "1 [$any]"         "MBP's slot taken: the first free Mac"       RUNNERS_JSON="$tmp/mbp-busy.json"
gate "1 [$mbp]"         "Studio paused, MBP busy: it waits there"    MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/mbp-full.json"
gate "1 [$any]"         "API error"                                  STATUS_TOKEN=bad RUNNERS_JSON=
gate "1 [$mbp] yes"     "an idle helper Mac takes unit tests"        MACS_PAUSED=mac-studio HELPER=on EVENT_NAME=push "$idle"
gate "2 [$mbp,$studio] yes" "the same on two Macs"                   HELPER=on EVENT_NAME=push "$idle"

# **MACS_PAUSED** (Thorsten's switch, 2026-12-28): a paused Mac takes no job, and nothing goes to
# the shared label, which would reach it too. Empty: as before (every check above).
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused: every shard to the MacBook Pro" WHERE=mac MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused, MBP busy: they wait for the MacBook Pro" WHERE=mac MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-busy.json"
shards "[$mbp,$mbp,$mbp,$mbp]"       "Studio paused, API error: still never the shared label" WHERE=mac MACS_PAUSED=mac-studio STATUS_TOKEN=bad RUNNERS_JSON=
shards "[$studio,$studio,$studio,$studio]" "MBP paused: every shard to the Mac Studio" WHERE=mac MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
shards "[$gh,$gh,$gh,$gh]"           "both paused: GitHub"                     WHERE=mac MACS_PAUSED="mbp,mac-studio" RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$any,$any,$any]"    "MACS_PAUSED empty: as before"            WHERE=mac MACS_PAUSED= RUNNERS_JSON="$tmp/both-idle.json"
shards "[$mbp,$any,$any,$any]"    "an unknown Mac paused: as before"        WHERE=mac MACS_PAUSED=other RUNNERS_JSON="$tmp/both-idle.json"
SHARD_NUMBERS="[1]" shards "[$mbp]"  "smoke, Studio paused, MBP one busy: the MacBook Pro" WHERE=mac SHARDS="[1]" MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/mbp-busy.json"
check mac "$mbp" "build, Studio paused, MBP busy: waits for the MacBook Pro" EVENT_NAME=push MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/mbp-full.json"
check mac "$mbp" "build, Studio paused, MBP idle"                          EVENT_NAME=push MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
check mac "$studio" "build, MBP paused: the Mac Studio"                    EVENT_NAME=push MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
check hosted "$gh" "build, both paused: GitHub"                            EVENT_NAME=push MACS_PAUSED="mbp mac-studio" RUNNERS_JSON="$tmp/both-idle.json"
testflight "$mbp" "Studio paused: the beta stays on the MacBook Pro"       EVENT_NAME=push TESTFLIGHT_ON_MAC=on MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
testflight "$gh"  "MBP paused: the beta goes to GitHub, never the Studio"  EVENT_NAME=push TESTFLIGHT_ON_MAC=on MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
upload "$gh"  "MBP paused: GitHub's Mac"                                   TESTFLIGHT_ON_MAC=on MACS_PAUSED=mbp RUNNERS_JSON="$tmp/both-idle.json"
upload "$mbp" "Studio paused: the MacBook Pro"                             TESTFLIGHT_ON_MAC=on MACS_PAUSED=mac-studio RUNNERS_JSON="$tmp/both-idle.json"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
