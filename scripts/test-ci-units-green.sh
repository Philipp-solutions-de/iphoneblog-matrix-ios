#!/usr/bin/env bash
# Tests for ci-units-green.py with made-up GitHub answers. Runs in "Test the choice" and by hand:
# scripts/test-ci-units-green.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
behind() { echo "{\"behind_by\":$1}" > "$tmp/compare.json"; }
# run <event> [sha] [conclusion] [repository] [base]: the one run GitHub knows
run() {
    printf '{"workflow_runs":[{"id":1,"event":"%s","head_sha":"%s","conclusion":"%s","head_repository":{"full_name":"%s"},"pull_requests":[{"base":{"ref":"%s"}}],"html_url":"https://example.invalid/1"}]}' \
        "$1" "${2:-abc}" "${3:-success}" "${4:-o/r}" "${5:-main}" > "$tmp/runs.json"
}
steps() { # conclusion of the unit tests, of the sign-in test
    printf '{"jobs":[{"name":"Build","conclusion":"success","steps":[]},{"name":"Tests (1/4)","conclusion":"success","steps":[{"name":"Unit tests","conclusion":"%s"},{"name":"Sign-in test","conclusion":"%s"}]}]}' "$1" "$2" > "$tmp/1.json"
}
check() { # yes or "", description, env...
    local want="$1" what="$2" got; shift 2
    if got="$(env -i PATH="$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=9 GITHUB_SHA=abc RUNS_JSON="$tmp/runs.json" COMPARE_JSON="$tmp/compare.json" JOBS_DIR="$tmp" "$@" \
        "$here/ci-units-green.py" 2>/dev/null)" && [[ "$(sed -n 's/^green=//p' <<<"$got")" == "$want" ]]; then
        echo "ok   $what"
    else echo "FAIL $what: want '$want', got '$got'"; fails=$((fails + 1)); fi
}
behind 0; steps success success
run workflow_dispatch;                      check yes "a green hand run of this commit had them"
run pull_request;                           check yes "a green pull request run, the commit has all of main"
behind 3;                                   check ""  "a pull request run, but main is ahead: other files"
run workflow_dispatch;                      check yes "main ahead does not matter to a hand run"
behind 0
run pull_request abc success o/r other;     check ""  "a pull request into another branch"
run pull_request abc success someone/r;     check ""  "a fork's run"
run workflow_dispatch def;                  check ""  "another commit"
run workflow_dispatch abc failure;          check ""  "a red run"
run workflow_dispatch;                      check ""  "only this run itself" GITHUB_RUN_ID=1
steps skipped success;                      check ""  "a run that left out the unit tests itself"
steps success skipped;                      check ""  "a run that left out the sign-in test"
echo '{"workflow_runs":[]}' > "$tmp/runs.json"; check "" "no run"
echo 'no JSON' > "$tmp/runs.json";          check ""  "no usable answer"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
