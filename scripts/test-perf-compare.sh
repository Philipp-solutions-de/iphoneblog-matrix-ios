#!/usr/bin/env bash
# Tests for perf-compare.py, with made-up logs: scripts/test-perf-compare.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
log() { # file open scroll: five values around each
    python3 - "$@" <<'PY'
import sys
name, o, s = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
def line(test, metric, unit, v):
    return f"x.swift:1: Test Case '-[PerfTests.PerformanceTests {test}]' measured [{metric}, {unit}] average: 1, values: [{', '.join(str(v + d) for d in (3, -1, 0, 1, -2))}], performanceMetricID:x\n"
with open(name, "w") as f:
    if o: f.write(line("testOpenThread", "Clock Monotonic Time", "s", o))
    if s: f.write(line("testScrollThread", "Hitch time ratio", "ms/s", s) + line("testScrollThread", "Late frames", "frames", 7))
PY
}
want() { # description, text, folder
    if python3 "$here/perf-compare.py" "$3" 1.2 main > "$tmp/out" && grep -qF -- "$2" "$tmp/out"; then echo "ok    $1"
    else echo "FAIL  $1: no \"$2\" in"; cat "$tmp/out"; fails=$((fails + 1)); fi
}
mkdir "$tmp/a" "$tmp/b"
for i in 1 2 3 4 5 6; do log "$tmp/a/$i-old.log" "$((14 + i % 3))" "$((160 + i))"; log "$tmp/a/$i-new.log" "$((14 + (i + 1) % 3))" "$((220 + i))"; done
log "$tmp/a/0-warmup.log" 99 999
want "a real difference is clear" "testScrollThread\`: new is **clearly slower** (+37%" "$tmp/a"
want "the same numbers in another order are not" "testOpenThread\`: no clear difference (+0%" "$tmp/a"
want "a round's number is its median; the warm-up does not count" "| testScrollThread | old | 163.5 ms/s | 161.0 – 166.0 |" "$tmp/a"
for i in 1 2 3 4; do log "$tmp/b/$i-old.log" 15 160; log "$tmp/b/$i-new.log" 30 160; done
log "$tmp/b/5-old.log" 15 160; log "$tmp/b/5-new.log" 0 160
want "fewer than five rounds give no verdict" "testOpenThread\`: not enough rounds" "$tmp/b"
want "a round without a number is named" "No number: round 5, new: testOpenThread." "$tmp/b"
(( fails == 0 )) && echo "all passed" || { echo "$fails failed"; exit 1; }
