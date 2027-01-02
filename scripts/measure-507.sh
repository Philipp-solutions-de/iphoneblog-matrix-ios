#!/usr/bin/env bash
# NEVER MERGE. The run that decides pull request 507 (scripts/measure-507.py holds the limits).
# "before" is main's seed, "after" is 507's; same build, same simulator, a fresh server each time,
# in the order B A A B B A, so a Mac that gets slower or faster meets both alike.
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/507
n=0
for kind in before after after before before after; do
    n=$((n + 1)); log="build/507/$n-$kind.log"
    if [[ "$kind" == before ]]; then
        export PERF_SEED=scripts/seed-perf-data-before.py PERF_ONLY=testOpenThread
    else
        export PERF_SEED=scripts/seed-perf-data.py PERF_ONLY=testOpenThread,testOpenThreadsList
    fi
    echo "507: round $n $kind, start $(date -u +%FT%TZ)"
    rm -f build/perf.log
    scripts/perf.sh once || echo "507: round $n $kind: perf.sh ended with $?"
    if [[ -f build/perf.log ]]; then
        cp build/perf.log "$log"
        # The steps before a red test, for the job's log: artifacts are not read.
        grep -aE -B 40 "error: -\[PerfTests" "$log" | tail -n 120 || true
    else
        : > "$log"
    fi
    echo "507: round $n $kind, end $(date -u +%FT%TZ)"
done
python3 scripts/measure-507.py build/507
