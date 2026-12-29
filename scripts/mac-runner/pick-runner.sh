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
#                           `runs-on` per test shard on our Macs or GitHub, and `helper=<json>`,
#                           the shard a helper Mac takes (empty when none does)
#
# The MacBook Pro comes first: a job goes to the label `mbp` while the MacBook Pro has a free
# instance for it, otherwise to `[self-hosted, macOS]`, which every instance on both Macs
# carries: the first that is free takes it. **A test shard needs the Mac's simulator slot, not
# only a free instance**: each Mac has one for CI (docs/mac-runner.md, "Simulator slots"), so a
# shard sent to the MacBook Pro's second instance beside a busy one waited there for up to 33
# minutes while the Mac Studio was idle (2026-12-23). So one shard goes to the MacBook Pro while
# none of its instances is busy, one to the Mac Studio while that is free, the rest to the first
# free instance on either. The Mac Studio's runners are offline while Game Mode is on (studio-switch.sh,
# Thorsten 2026-12-03); then a job for `[self-hosted, macOS]` waits for the MacBook Pro.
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
#   SECOND         shards only: the Mac that takes the next shard (default mac-studio)
#   WHERE          shards only: what "Pick a runner" answered (mac or hosted)
#   SHARDS         shards only: their numbers as a JSON list, or how many (default 4)
#   HELPER         shards only: "on" (the repository variable HELPER_SHARDS) lets an idle helper
#                  Mac take the last shard of a full run (docs/mac-runner.md, "A helper Mac's
#                  shard"); EVENT_NAME must be pull_request or workflow_dispatch (build.yml
#                  keeps hand runs on main and tags away)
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
second="${SECOND:-mac-studio}"
read -r -a macs <<<"${MACS:-mbp mac-studio}"
uploader="$first"   # the TestFlight upload's Mac: a pause never moves it to another one

# A paused Mac drops out of the list; the first and second Macs are taken from what is left, and
# the shared label names the one Mac left, or GitHub when none is.
paused=" $(tr ',' ' ' <<<"${MACS_PAUSED:-}") "
is_paused() { [[ "$paused" == *" $1 "* ]]; }
left=()
for m in "${macs[@]}"; do is_paused "$m" || left+=("$m"); done
if (( ${#left[@]} < ${#macs[@]} )); then
    macs=(${left[@]+"${left[@]}"})
    is_paused "$first" && first="${macs[0]:-}"
    if is_paused "$second" || [[ "$second" == "$first" ]]; then
        second=""
        for m in ${macs[@]+"${macs[@]}"}; do [[ "$m" == "$first" ]] || { second="$m"; break; }; done
    fi
    case "${#macs[@]}" in
    0) mac="$hosted" ;;
    1) mac="[\"self-hosted\",\"${macs[0]}\"]" ;;
    esac
    echo "paused (MACS_PAUSED):$paused; jobs for our Macs go to ${mac}" >&2
fi
first_on="[\"self-hosted\",\"$first\"]"
second_on="[\"self-hosted\",\"$second\"]"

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

if [[ "${1:-}" == shards ]]; then
    # The shards' numbers: a JSON list ("[1]" on a smoke run, "[1, 2, 3, 4]" on a full one) or
    # a count.
    if [[ "${SHARDS:-4}" == \[* ]]; then
        read -r -a numbers <<<"$(jq -r 'map(tostring) | join(" ")' <<<"$SHARDS")"
    else
        read -r -a numbers <<<"$(seq -s ' ' 1 "${SHARDS:-4}")"
    fi
    n="${#numbers[@]}"
    matrix() { # runs-on of each shard, in order → {"include":[{"shard":1,"runs-on":…},…]}
        # A helper Mac's shard goes to `helper=` instead: its own job, without write rights.
        local i=0 out="" r helper=""
        for r in "$@"; do
            if [[ "$r" == '["helper"]' ]]; then
                helper="{\"include\":[{\"shard\":${numbers[$i]},\"runs-on\":$r,\"where\":\"helper\"}]}"
            else
                out="${out:+$out,}{\"shard\":${numbers[$i]},\"runs-on\":$r}"
            fi
            i=$((i + 1))
        done
        echo "matrix={\"include\":[$out]}"
        echo "helper=$helper"
        echo "ours=$mac"   # our Macs' shared label, or the one Mac not paused (MACS_PAUSED)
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
    # **A helper Mac takes the last shard** of a full run (two shards or more) while one is online
    # and idle and HELPER is on. Only a test shard: no build, no TestFlight, no smoke run that a
    # pull request waits on. Its runner carries only the label `helper`, named helper-<6 hex>.
    # **No whole shard any more** (2026-12-29): on the second trial a helper Mac ran a shard's tests
    # at 3.3 times the MacBook Pro's time, slower as it went (1.1 at first, 4 to 8 after 20 minutes),
    # and past its 60 minutes after 28 of 122 tests: every full run would wait an hour for the
    # fallback. HELPER (Thorsten's switch) is read and changes nothing here until a helper Mac gets a
    # small fixed set of its own (ios#638); its jobs in build.yml stay skipped.
    helper=0
    n_ours=$((n - helper))
    here="$(slot_of "$first" "$json")" there="$(slot_of "$second" "$json")"
    (( here <= n_ours )) || here=$n_ours
    (( here + there <= n_ours )) || there=$((n_ours - here))
    (( helper == 0 )) || echo "mac: a helper Mac is idle and takes the last shard" >&2
    echo "mac: simulator slot free: $(title "$first") $here, $(title "$second") $there; $((n_ours - here - there)) shard(s) to the first free instance on either Mac" >&2
    matrix $(for i in $(seq 1 "$n"); do
        if (( i <= here )); then echo "$first_on"; elif (( i <= here + there )); then echo "$second_on"
        # `helper` alone: a helper Mac carries only that label, not self-hosted or macOS, so
        # none of our other Mac jobs can land there (2026-12-28: asked with self-hosted, the
        # trial run's shard found no runner).
        elif (( i > n_ours )); then echo '["helper"]'; else echo "$mac"; fi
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
