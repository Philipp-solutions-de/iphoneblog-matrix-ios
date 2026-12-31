#!/usr/bin/env bash
# Keeps the crash reports written since a job started, for the artifact "logs-n": they sit in the
# runner user's home, which we cannot read (docs/mac-runner.md, "Crash reports").
#
#   scripts/crash-reports.sh STARTED FOLDER     STARTED in seconds since 1970 (TESTS_STARTED)
#
# Since the job's start, not of the last hour: on 2026-12-28 the app crashed in a shard's first
# minutes, the shard ran on for 80 more, and its report was gone. A crash of the app also becomes
# a warning on the run's page: a test that is green on its second try leaves the job green.
# No report at all after a test ended with "crashed" means a kill (watchdog, jetsam), not a crash.
# Never fails. Test hook: REPORTS, the folder to look in.
set -uo pipefail
started="${1:-}" out="${2:-build/crashes}"
from="${REPORTS:-$HOME/Library/Logs/DiagnosticReports}"
mkdir -p "$out"
ls -lt "$from" 2>&1 | head -30
if [[ ! "$started" =~ ^[0-9]+$ ]]; then
    echo "crash-reports.sh: the job's start is not known; every report of the last four hours" >&2
    started=$(( $(date +%s) - 4 * 3600 ))
fi
mark="$(mktemp)"; trap 'rm -f "$mark"' EXIT
# macOS's date, else Linux's: the script's own test runs on Linux too.
touch -t "$(date -r "$started" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$started" +%Y%m%d%H%M.%S)" "$mark"
find "$from" -iname '*.ips' -newer "$mark" -exec cp -p {} "$out"/ \; 2>/dev/null
echo "kept since the job's start:"
ls -l "$out"
for report in "$out"/iphoneblog*.ips; do
    [[ -f "$report" ]] || continue
    echo "::warning title=The app crashed::$(basename "$report"), in this job's logs under crashes"
done
exit 0
