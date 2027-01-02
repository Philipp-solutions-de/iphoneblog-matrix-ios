#!/usr/bin/env bash
# Decide where "Build and test" runs: the self-hosted Macs or GitHub's hosted runner
# (docs/mac-runner.md, "Which runner"). Called twice by build.yml:
#
#   pick-runner.sh          job "Pick a runner": prints `where=mac|hosted` and `runs-on=<json>`
#                           for "Build", and `testflight=<json>` for the TestFlight jobs
#   pick-runner.sh upload   jobs "Where the upload goes", right before a TestFlight job: prints
#                           `testflight=<json>`: the MacBook Pro while one of its instances is
#                           free now, else GitHub's Mac (a shard waiting there for the Mac's
#                           simulator slot held the beta up to 90 minutes, 2026-12-28)
#   pick-runner.sh shards   job "Send the shards", after "Build": prints `matrix=<json>`, one
#                           `runs-on` per test shard on our Macs or GitHub, and `helper=yes` when
#                           an idle helper Mac takes unit tests off shard 1 (else empty)
#   pick-runner.sh gate     job "Send the core paths" (docs/releasing.md, "The core gate"): the
#                           same two lines and `of=1|2`: one part, or two while two Macs have
#                           their simulator slot free, so that they test at the same time. Only
#                           here a job names the Mac Studio: free this minute, it starts at once,
#                           and under the shared label the part could land on the MacBook Pro's
#                           second instance and wait there for the first part
#
# The MacBook Pro comes first: a job goes to the label `mbp` while the MacBook Pro has a free
# instance for it, otherwise to `[self-hosted, macOS]`, which every instance on both Macs
# carries: the first that is free takes it. **A test shard needs the Mac's simulator slot, not
# only a free instance**: each Mac has one for CI (docs/mac-runner.md, "Simulator slots"), so a
# shard sent to the MacBook Pro's second instance beside a busy one waited there for up to 33
# minutes while the Mac Studio was idle (2026-12-23). So one shard goes to the MacBook Pro while
# none of its instances is busy, the rest to the first free instance on either Mac. **No job is
# sent to the Mac Studio by its own label** (2026-12-30): its runners go offline whenever somebody
# uses it (studio-switch.sh), and a job that names it would wait there for hours. For
# `[self-hosted, macOS]` the Studio helps while it is free, and the MacBook Pro takes the rest.
# The TestFlight jobs go to the MacBook Pro while any of its instances is online, busy or not,
# and to GitHub's Mac otherwise (Thorsten, 2026-12-04: his Mac, the Apple key may live there).
# Outputs go to stdout for $GITHUB_OUTPUT, the reason to stderr.
#
# Input, all from the environment:
#   EVENT_NAME     github.event_name
#   HEAD_REPO      github.event.pull_request.head.repo.full_name (empty unless pull_request)
#   REPO           github.repository
#   MAC_RUNNER     the repository variable: "off" sends every job to GitHub
#   FIRST          the Mac that comes first (default mbp); its label and name prefix
#   MACS           every Mac's label and name prefix (default "mbp mac-studio")
#   WHERE          shards only: what "Pick a runner" answered (mac or hosted)
#   SHARDS         shards only: their numbers as a JSON list, or how many (default 4)
#   HELPER         shards only: "on" (the repository variable HELPER_SHARDS) lets an idle helper
#                  Mac take unit tests off shard 1 (docs/mac-runner.md, "A helper Mac's unit
#                  tests"); EVENT_NAME must be pull_request, workflow_dispatch or push
#                  (main and release tags)
#   TESTS          shards only: smoke, full, only (named tests) or core (the core gate); a smoke
#                  run needs no helper
#   MACS_PAUSED    the repository variable: Macs that take no job now, by label ("mac-studio";
#                  Thorsten's switch, 2026-12-28: a game Game Mode does not see keeps the Mac
#                  Studio's runner online). Their jobs go to the other Mac by its own label, never
#                  to the shared `[self-hosted, macOS]`; with every Mac paused, to GitHub. The beta
#                  never leaves the MacBook Pro for another Mac. Empty: as before.
#   STATUS_TOKEN   a token that may read the repository's runners (Administration: read)
#   RUNNERS_JSON   test hook: a file holding the API's answer instead of asking GitHub
set -euo pipefail

hosted='"xcode-27"'
mac='["self-hosted","macOS"]'
first="${FIRST:-mbp}"
read -r -a macs <<<"${MACS:-mbp mac-studio}"
uploader="$first"   # the TestFlight upload's Mac: a pause never moves it to another one

# A paused Mac drops out of the list; the first Mac is taken from what is left, and the
# shared label names the one Mac left, or GitHub when none is.
paused=" $(tr ',' ' ' <<<"${MACS_PAUSED:-}") "
is_paused() { [[ "$paused" == *" $1 "* ]]; }
left=()
for m in "${macs[@]}"; do is_paused "$m" || left+=("$m"); done
if (( ${#left[@]} < ${#macs[@]} )); then
    macs=(${left[@]+"${left[@]}"})
    is_paused "$first" && first="${macs[0]:-}"
    case "${#macs[@]}" in
    0) mac="$hosted" ;;
    1) mac="[\"self-hosted\",\"${macs[0]}\"]" ;;
    esac
    echo "paused (MACS_PAUSED):$paused; jobs for our Macs go to ${mac}" >&2
fi
first_on="[\"self-hosted\",\"$first\"]"

title() { # label → what the reason calls it
    case "$1" in mbp) echo "the MacBook Pro" ;; mac-studio) echo "the Mac Studio" ;; *) echo "the Mac $1" ;; esac
}
runners_json() {
    if [[ -n "${RUNNERS_JSON:-}" ]]; then
        cat "$RUNNERS_JSON"
    else
        curl -fsS -m 20 -H "Authorization: Bearer $STATUS_TOKEN" \
            -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
            "https://api.github.com/repos/$REPO/actions/runners?per_page=100"
    fi
}
# A Mac's instances are named <label>, <label>-2 … (setup.sh).
instances='[.runners[] | select(.name == $m or (.name | test("^" + $m + "-[0-9]+$")))]'
state_of() { # machine, json → "online, n free", "offline" or "missing"
    jq -r --arg m "$1" "$instances"' as $r |
        [$r[] | select(.status == "online")] as $on |
        if ($r | length) == 0 then "missing"
        elif ($on | length) == 0 then "offline"
        else "online, \([$on[] | select(.busy | not)] | length) free" end' <<<"$2"
}
free_of() { # machine, json → number of online instances without a job
    jq -r --arg m "$1" "[$instances"'[] | select(.status == "online" and (.busy | not))] | length' <<<"$2"
}
slot_of() { # machine, json → 1 while its one simulator slot can be free: an instance is free, none busy
    jq -r --arg m "$1" "[$instances"'[] | select(.status == "online")] |
        if length > 0 and all(.busy | not) then 1 else 0 end' <<<"$2"
}

of=""
if [[ "${1:-}" == gate ]]; then
    # Two parts on one Mac would run one after the other, each with its own start: then one is faster.
    of=1 free=()
    if json="$(runners_json)"; then
        for m in ${macs[@]+"${macs[@]}"}; do
            (( $(slot_of "$m" "$json") == 0 )) || free+=("[\"self-hosted\",\"$m\"]")
        done
    fi
    (( ${#free[@]} < 2 )) || of=2
    echo "of=$of"
    echo "mac: the core paths in $of part(s)" >&2
    SHARDS="$of"
    set -- shards
fi

if [[ "${1:-}" == shards ]]; then
    # The shards' numbers: a JSON list ("[1]" on a smoke run, "[1, 2, 3, 4]" on a full one) or
    # a count.
    if [[ "${SHARDS:-4}" == \[* ]]; then
        read -r -a numbers <<<"$(jq -r 'map(tostring) | join(" ")' <<<"$SHARDS")"
    else
        read -r -a numbers <<<"$(seq -s ' ' 1 "${SHARDS:-4}")"
    fi
    n="${#numbers[@]}"
    helper=""
    matrix() { # runs-on of each shard, in order → {"include":[{"shard":1,"runs-on":…},…]}
        local i=0 out="" r
        for r in "$@"; do
            out="${out:+$out,}{\"shard\":${numbers[$i]},\"runs-on\":$r}"
            i=$((i + 1))
        done
        echo "matrix={\"include\":[$out]}"
        echo "helper=$helper"
    }
    if [[ "${WHERE:-}" != mac ]]; then
        echo "hosted: every shard on GitHub" >&2
        matrix $(for _ in $(seq 1 "$n"); do echo "$hosted"; done)
        exit 0
    fi
    if ! json="$(runners_json)"; then
        echo "mac: GitHub's runner API did not answer; every shard to the first free instance" >&2
        matrix $(for _ in $(seq 1 "$n"); do echo "$mac"; done)
        exit 0
    fi
    # **An idle helper Mac takes unit tests off shard 1** (docs/mac-runner.md, "A helper Mac's unit
    # tests"), never a shard: on the second trial one ran a shard's tests at 3.3 times the MacBook
    # Pro's time and past its 60 minutes after 28 of 122 tests (2026-12-29). Not on a smoke run,
    # which is over before a helper Mac is. Its runner carries only the label `helper`, named
    # helper-<6 hex>.
    if [[ "${HELPER:-}" == on && "${EVENT_NAME:-}" =~ ^(pull_request|workflow_dispatch|push)$ && "${TESTS:-}" =~ ^(full|only|core)$ ]]; then
        helper="$(jq -r 'if any(.runners[]; (.name | test("^helper-[0-9a-f]{6}$")) and .status == "online" and (.busy | not)) then "yes" else "" end' <<<"$json")"
        [[ -z "$helper" ]] || echo "mac: a helper Mac is idle and takes unit tests off shard 1" >&2
    fi
    if [[ "$of" == 2 ]]; then   # the core gate on two free Macs
        matrix "${free[0]}" "${free[1]}"
        exit 0
    fi
    here="$(slot_of "$first" "$json")"
    (( here <= n )) || here=$n
    echo "mac: simulator slot free on $(title "$first"): $here; $((n - here)) shard(s) to the first free instance on any of our Macs" >&2
    matrix $(for i in $(seq 1 "$n"); do
        if (( i <= here )); then echo "$first_on"; else echo "$mac"; fi
    done)
    exit 0
fi

if [[ "${1:-}" == upload ]]; then
    # The same switch and the same way back as the pick below: only with TESTFLIGHT_ON_MAC=on,
    # and GitHub's Mac whenever the MacBook Pro cannot take the upload at once. An upload needs
    # no simulator slot, so any free instance there will do.
    upload() { echo "$2" >&2; echo "testflight=$1"; exit 0; }
    [[ "${TESTFLIGHT_ON_MAC:-}" == on ]] || upload "$hosted" "upload on GitHub's Mac: TESTFLIGHT_ON_MAC is not on"
    [[ -n "${STATUS_TOKEN:-}" || -n "${RUNNERS_JSON:-}" ]] ||
        upload "$hosted" "upload on GitHub's Mac: no MAC_RUNNER_STATUS_TOKEN, so the MacBook Pro's state is unknown"
    json="$(runners_json)" || upload "$hosted" "upload on GitHub's Mac: GitHub's runner API did not answer"
    ! is_paused "$uploader" || upload "$hosted" "upload on GitHub's Mac: $(title "$uploader") is paused (MACS_PAUSED)"
    state="$(state_of "$uploader" "$json")"
    if (( $(free_of "$uploader" "$json") > 0 )); then
        upload "[\"self-hosted\",\"$uploader\"]" "upload on $(title "$uploader"): $state"
    fi
    upload "$hosted" "upload on GitHub's Mac: $(title "$uploader") is $state, no instance free for it now"
fi

testflight="$hosted"
answer() { # where, runs-on, reason
    echo "$3" >&2
    [[ "$testflight" == "$hosted" ]] || echo "TestFlight on $(title "$uploader")" >&2
    echo "where=$1"; echo "runs-on=$2"; echo "testflight=$testflight"
    exit 0
}

# Strangers' code never reaches a Mac. A pull request from a fork, or any event this list
# does not know, goes to GitHub. The weekly run stays there on purpose: it checks the hosted
# image the TestFlight job needs.
case "${EVENT_NAME:-}" in
push|workflow_dispatch) ;;
pull_request)
    [[ -n "${HEAD_REPO:-}" && "${HEAD_REPO}" == "${REPO:-}" ]] ||
        answer hosted "$hosted" "hosted: pull request from ${HEAD_REPO:-an unknown repository}, not $REPO"
    ;;
*) answer hosted "$hosted" "hosted: event ${EVENT_NAME:-none} always runs on GitHub" ;;
esac
[[ "${MAC_RUNNER:-}" != "off" ]] || answer hosted "$hosted" "hosted: repository variable MAC_RUNNER is off"
[[ -n "${STATUS_TOKEN:-}" || -n "${RUNNERS_JSON:-}" ]] ||
    answer hosted "$hosted" "hosted: no MAC_RUNNER_STATUS_TOKEN, so the Macs' state is unknown"
json="$(runners_json)" || answer hosted "$hosted" "hosted: GitHub's runner API did not answer (token expired?)"

# TestFlight on the MacBook Pro only with TESTFLIGHT_ON_MAC=on (a repository variable): a switch
# back to GitHub's Mac when the Mac cannot sign. On 2026-12-04 codesign there answered
# errSecInternalComponent (builds 510, 521): the Apple WWDR G3 intermediate was missing (setup.sh).
if [[ "${TESTFLIGHT_ON_MAC:-}" == "on" ]]; then
    is_paused "$uploader" || [[ "$(state_of "$uploader" "$json")" != online* ]] ||
        testflight="[\"self-hosted\",\"$uploader\"]"
fi

# While any Mac is online, busy or not, the run goes to the Macs and a queued job waits there
# rather than on GitHub, where a run takes over 100 minutes. Only when no Mac is online does
# GitHub take it.
any_online=no seen=""
for m in ${macs[@]+"${macs[@]}"}; do
    state="$(state_of "$m" "$json")"
    seen="${seen:+$seen, }$(title "$m") is $state"
    [[ "$state" != online* ]] || any_online=yes
done
[[ "$any_online" == yes ]] || answer hosted "$hosted" "hosted: $seen"
if (( $(free_of "$first" "$json") > 0 )); then
    answer mac "$first_on" "mac: $seen; the build on $(title "$first")"
fi
answer mac "$mac" "mac: $seen; the build on the first free instance"
