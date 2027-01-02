#!/usr/bin/env bash
# Tests for sdk-report.sh, with a stand-in for gh. Runs in sdk-report.yml before the report, and by
# hand: scripts/test-sdk-report.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/notes"
cat > "$tmp/bin/gh" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
"api "*/jobs*) echo "Tests (2/4)" ;;
"api "*/contents/*) printf 'packages:\n    exactVersion: 26.12.22\n    exactVersion: 2.42.1\n' | base64 ;;
"api "*) [[ "$FAKE_BRANCH" != broken ]] || { echo "HTTP 401" >&2; exit 1; }
    printf '%s\t%s\t%s\tabc\thttps://example.org/run\n' "$FAKE_BRANCH" "$FAKE_STATUS" "$FAKE_CONCLUSION" ;;
"issue list") [[ "$*" == *"--label sdk-update --state open"* ]] && echo "$FAKE_OPEN" ;;
*) echo "$*" >> "$CALLS" ;;
esac
FAKE
chmod +x "$tmp/bin/gh"
echo '{"conclusion":"failure","run_attempt":1,"run_number":10}' > "$tmp/run.json"
echo '{"workflow_runs":[]}' > "$tmp/runs.json"
echo '{"jobs":[{"id":1,"name":"Tests (2/4)","conclusion":"failure"}]}' > "$tmp/jobs.json"
fails=0
check() { # description, branch, status, conclusion, open issue, annotation, wanted call ("" = none)
    printf '[{"message":"%s"}]' "$6" > "$tmp/notes/1.json"; : > "$tmp/calls"
    env -i PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" FAKE_BRANCH="$2" FAKE_STATUS="$3" FAKE_CONCLUSION="$4" FAKE_OPEN="$5" \
        GH_REPO=o/r GITHUB_REPOSITORY=o/r RUN_JSON="$tmp/run.json" RUNS_JSON="$tmp/runs.json" JOBS_JSON="$tmp/jobs.json" \
        ANNOTATIONS_DIR="$tmp/notes" "$here/sdk-report.sh" 7 > "$tmp/log" 2>&1 || echo "EXIT $?" >> "$tmp/calls"
    local got; got="$(grep -v "^label " "$tmp/calls" || true)"
    if [[ -z "$7" && -z "$got" ]] || [[ -n "$7" && "$got" == "$7"* ]]; then echo "ok   $1"
    else echo "FAIL $1: want \"$7\", got \"$got\""; fails=$((fails + 1)); fi
}
own="Process completed with exit code 65."
red="Red with Matrix SDK 26.12.22, in: Tests (2/4). https://example.org/run"
check "red, no issue open: one opens"           sdk-bump completed failure   ""  "$own" "issue create --title The weekly Matrix SDK update is red --label sdk-update --body $red"
check "red, one open: a comment there"          sdk-bump completed failure   12  "$own" "issue comment 12 --body $red"
check "green closes the open one"               sdk-bump completed success   12  ""     "issue close 12 --comment Green with Matrix SDK 26.12.22"
check "green, none open: nothing"               sdk-bump completed success   ""  ""     ""
check "cancelled: nothing"                      sdk-bump completed cancelled 12  ""     ""
check "a Mac dropped it, it runs again: nothing" sdk-bump completed failure  12  "The runner has received a shutdown signal." ""
check "already running again: nothing"          sdk-bump in_progress none    12  "$own" ""
check "another branch: nothing"                 main     completed failure   ""  "$own" ""
check "GitHub does not answer: the job is red"  broken   completed failure   ""  "$own" "EXIT 1"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
