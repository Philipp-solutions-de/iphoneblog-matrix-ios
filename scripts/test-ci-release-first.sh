#!/usr/bin/env bash
# Tests for ci-release-first.py, with the API's answers from files. Runs in the job "Pick a
# runner" before the pick, and by hand: scripts/test-ci-release-first.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/jobs"
run() { # id:status:branch:event[:head repository, default o/r]
    local i s b e h
    IFS=: read -r i s b e h <<<"$1"
    printf '{"id":%s,"status":"%s","head_branch":"%s","event":"%s","head_repository":{"full_name":"%s"},"html_url":"https://example.invalid/%s"}' "$i" "$s" "$b" "$e" "${h:-o/r}" "$i"
}
runs() { # file, runs…
    local file="$1"; shift
    local items="" r
    for r in "$@"; do items="${items:+$items,}$(run "$r")"; done
    printf '{"workflow_runs":[%s]}' "$items" > "$tmp/$file"
}
jobs() { # run id, name=status…
    local id="$1"; shift
    local items="" j
    for j in "$@"; do items="${items:+$items,}{\"name\":\"${j%%=*}\",\"status\":\"${j#*=}\"}"; done
    printf '{"jobs":[%s]}' "$items" > "$tmp/jobs/$id.json"
}
runs none.json      1:in_progress:topic:pull_request 2:completed:v1.2.0-rc5:push
runs queued.json    1:in_progress:topic:pull_request 3:queued:v1.2.0-rc6:push
runs building.json  1:in_progress:topic:pull_request 4:in_progress:v1.2.0-rc6:push
runs testing.json   1:in_progress:topic:pull_request 5:in_progress:v1.2.0-rc6:push
runs done.json      1:in_progress:topic:pull_request 6:completed:v1.2.0-rc6:push
runs two.json       1:in_progress:topic:pull_request 5:in_progress:v1.2.0-rc6:push 7:in_progress:v1.2.1-rc1:push
runs onlyself.json  9:in_progress:v1.2.0-rc6:push
runs branchv.json   1:in_progress:topic:pull_request 8:in_progress:v2-ideas:pull_request
runs mainbuild.json 4:in_progress:main:push
runs maintest.json  5:in_progress:main:push
runs prbuild.json   4:in_progress:topic:pull_request
runs forkbuild.json 4:in_progress:topic:pull_request:someone/fork
runs coregate.json  10:in_progress:v1.3.0-rc1:push
runs latebuild.json 4:in_progress:sdk-bump:workflow_dispatch 8:in_progress:main:workflow_dispatch
echo '{"message":"Bad credentials"}' > "$tmp/garbage.json"
jobs 3
jobs 4 "Pick a runner=completed" "Build=in_progress"
jobs 5 "Build=completed" "Tests (1/4)=in_progress" "Tests (2/4)=in_progress" "Tests (3/4)=completed" "Tests (4/4)=in_progress"
jobs 7 "Build=completed" "Tests (1/4)=in_progress" "Tests (2/4)=queued" "Tests (3/4)=queued" "Tests (4/4)=queued"
jobs 8 "Build=in_progress"
jobs 10 "Build=completed" "Core paths / Part 1 of 1=in_progress" "Send the shards=in_progress"
fails=0
check() { # want busy|free, description, mode, env…
    local want="$1" what="$2" mode="$3"; shift 3
    local out
    out="$(env -i PATH="$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=9 GITHUB_EVENT_NAME=pull_request \
        GITHUB_REF=refs/pull/1/merge HEAD_REPO=o/r JOBS_DIR="$tmp/jobs" MAX_WAIT=0 POLL=0 \
        "$@" python3 "$here/ci-release-first.py" "$mode" 2>/dev/null)"
    if grep -qx "release=$want" <<<"$out"; then
        echo "ok   $what"
    else
        echo "FAIL $what: want $want, got $(tr '\n' ' ' <<<"$out")"; fails=$((fails + 1))
    fi
}
check free "no release run: a pull request goes on"         wait RUNS_JSON="$tmp/none.json"
check busy "a queued release run: a pull request waits"      wait RUNS_JSON="$tmp/queued.json"
check busy "a release run still building: it waits"         wait RUNS_JSON="$tmp/building.json"
check free "a release run with every shard on a Mac: goes on" wait RUNS_JSON="$tmp/testing.json"
check busy "a release run in its core gate, the full suite still to come: waits" wait RUNS_JSON="$tmp/coregate.json"
check free "a finished or cancelled release run: goes on"    wait RUNS_JSON="$tmp/done.json"
check busy "two release runs, one with shards waiting: waits" wait RUNS_JSON="$tmp/two.json"
check free "a branch named v… is no release run"             wait RUNS_JSON="$tmp/branchv.json"
check free "an answer it does not understand: goes on"       wait RUNS_JSON="$tmp/garbage.json"
check free "no answer at all: goes on"                       wait RUNS_JSON="$tmp/missing.json"
check free "a run by hand on a branch waits only for a release" wait RUNS_JSON="$tmp/none.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/topic
check busy "a run by hand on a branch behind a release waits" wait RUNS_JSON="$tmp/queued.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/topic
check busy "main waits for a release run"                    wait RUNS_JSON="$tmp/queued.json" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
check free "main never waits for a pull request"             wait RUNS_JSON="$tmp/prbuild.json" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
check busy "a pull request waits while main builds"          wait RUNS_JSON="$tmp/mainbuild.json"
check free "a pull request goes on once main's shards are on a Mac" wait RUNS_JSON="$tmp/maintest.json"
check free "a pull request never waits for another"          wait RUNS_JSON="$tmp/prbuild.json"
check free "a pull request never waits for the night or the SDK" wait RUNS_JSON="$tmp/latebuild.json"
check busy "a hand run on a branch waits for main"           wait RUNS_JSON="$tmp/mainbuild.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/topic
check free "a hand run on a branch never waits for a pull request" wait RUNS_JSON="$tmp/prbuild.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/topic
check busy "the SDK update waits for a pull request"         wait RUNS_JSON="$tmp/prbuild.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/sdk-bump
check busy "the nightly run waits for a pull request"        wait RUNS_JSON="$tmp/prbuild.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main NIGHTLY=true
check free "a fork's pull request holds no one (GitHub's Macs)" wait RUNS_JSON="$tmp/forkbuild.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/sdk-bump
check free "the night or SDK never waits for another of its kind" wait RUNS_JSON="$tmp/latebuild.json" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/sdk-bump
check busy "60 minutes in all: waited at the pick, gives up at the shards" wait RUNS_JSON="$tmp/mainbuild.json" MAX_WAIT=3600 WAITED=3600
check free "a release run never waits for another"           wait RUNS_JSON="$tmp/queued.json" GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/v1.2.1-rc1
check free "a fork's pull request never waits"               wait RUNS_JSON="$tmp/queued.json" HEAD_REPO=someone/fork
check free "a scheduled run never waits"                     wait RUNS_JSON="$tmp/queued.json" GITHUB_EVENT_NAME=schedule
check free "the run itself is no other release run"          nightly RUNS_JSON="$tmp/onlyself.json"
check free "the night runs without a release run"            nightly RUNS_JSON="$tmp/none.json"
check busy "the night skips while a release run waits"       nightly RUNS_JSON="$tmp/queued.json"
check busy "the night skips while a release run tests"       nightly RUNS_JSON="$tmp/testing.json"
check free "the night runs after a finished release run"     nightly RUNS_JSON="$tmp/done.json"
check free "the night runs when GitHub does not answer"      nightly RUNS_JSON="$tmp/garbage.json"
# The night's page says why it did not test.
env -i PATH="$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=9 RUNS_JSON="$tmp/queued.json" \
    GITHUB_STEP_SUMMARY="$tmp/summary.md" python3 "$here/ci-release-first.py" nightly >/dev/null 2>&1
if grep -q "v1.2.0-rc6.*not green" "$tmp/summary.md"; then echo "ok   the skipped night says why on its page"
else echo "FAIL the skipped night's page: $(cat "$tmp/summary.md" 2>/dev/null)"; fails=$((fails + 1)); fi
# A wait that ends because the release run reached the Macs: the loop polls, then goes on.
cp "$tmp/queued.json" "$tmp/moving.json"
( sleep 1; cp "$tmp/testing.json" "$tmp/moving.json" ) &
out="$(env -i PATH="$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=9 GITHUB_EVENT_NAME=pull_request \
    GITHUB_REF=refs/pull/1/merge HEAD_REPO=o/r JOBS_DIR="$tmp/jobs" MAX_WAIT=30 POLL=1 \
    RUNS_JSON="$tmp/moving.json" python3 "$here/ci-release-first.py" wait 2>/dev/null)"
wait
if grep -qx release=free <<<"$out"; then echo "ok   a waiting run goes on once the release run is on the Macs"
else echo "FAIL the wait did not end: $out"; fails=$((fails + 1)); fi
(( fails == 0 )) && echo "all passed" || { echo "$fails failed"; exit 1; }
