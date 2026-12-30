#!/usr/bin/env bash
# A red build of the weekly SDK update opens one issue, or adds to the open one; a green one closes
# it (docs/architecture.md, "Following the SDK"). Called by sdk-report.yml when a run of "Build" on
# the branch sdk-bump has ended:  scripts/sdk-report.sh <run id>
# Its label is sdk-update, not the nightly's build-failure: a green nightly on main says nothing
# about a new SDK and must not close it. Tests: scripts/test-sdk-report.sh
# Environment: GH_TOKEN, GH_REPO, GITHUB_REPOSITORY and GITHUB_TOKEN (ci-requeue.py).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
run="${1:?usage: sdk-report.sh <run id>}"
: "${GH_REPO:?}"

# In a variable first: a failed call inside <(…) would read as "nothing to report".
about="$(gh api "repos/$GH_REPO/actions/runs/$run" \
    --jq '[.head_branch, .status, (.conclusion // "none"), .head_sha, .html_url] | @tsv')"
IFS=$'\t' read -r branch status conclusion sha url <<<"$about"
[[ "$branch" == sdk-bump ]] || { echo "Run $run is on $branch, not on sdk-bump: nothing to report."; exit 0; }
# requeue.yml was faster and the run is under way again: its next end counts.
[[ "$status" == completed ]] || { echo "Run $run is $status again: nothing to report yet."; exit 0; }
case "$conclusion" in
success|failure|timed_out|startup_failure) ;;
*) echo "Run $run ended $conclusion: neither red nor green, nothing to report."; exit 0 ;;
esac

version="$(gh api "repos/$GH_REPO/contents/project.yml?ref=$sha" --jq .content | base64 -d |
    sed -nE 's/^ *exactVersion: *([0-9A-Za-z.+-]+).*/\1/p' | sed -n 1p)"
version="${version:-unknown version}"
open="$(gh issue list --label sdk-update --state open --json number --jq '.[0].number // empty')"

if [[ "$conclusion" == success ]]; then
    if [[ -n "$open" ]]; then
        gh issue close "$open" --comment "Green with Matrix SDK $version: $url. The branch \`sdk-bump\` can be merged."
    fi
    echo "Green with Matrix SDK $version."
    exit 0
fi

# A run a Mac dropped starts again by itself (requeue.yml): not the SDK's doing.
if NO_RERUN=1 "$here/ci-requeue.py" "$run" 2>/dev/null | grep -qx "requeue=yes"; then
    echo "A Mac dropped run $run, and it runs again: nothing to report yet."
    exit 0
fi
failed="$(gh api "repos/$GH_REPO/actions/runs/$run/jobs?filter=latest&per_page=100" \
    --jq '[.jobs[] | select(.conclusion == "failure") | .name] | join(", ")')"
line="Red with Matrix SDK $version, in: ${failed:-no job named}. $url"
if [[ -n "$open" ]]; then
    gh issue comment "$open" --body "$line"
else
    gh label create sdk-update --color C5DEF5 --description "The weekly build with the newest Matrix SDK is red" 2>/dev/null || true
    gh issue create --title "The weekly Matrix SDK update is red" --label sdk-update --body "$line

The branch \`sdk-bump\` moves the pinned SDK to its newest release, and its build failed. \`main\` keeps the old version until this is fixed (docs/architecture.md, \"Following the SDK\"). Later red builds are added here; a green one closes this issue."
fi
