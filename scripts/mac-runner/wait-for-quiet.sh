#!/usr/bin/env bash
# Hold a test shard until the Mac is quiet enough for it (docs/mac-runner.md, "A quiet Mac").
# The Mac Studio also carries the local sessions' simulators; under a load of 850 the UI tests ran
# into their timeouts (2026-12-23). GitHub's API knows a runner's state but not its load, so
# pick-runner.sh cannot ask: the job asks here, on the Mac, before its simulator boots.
#
#   wait-for-quiet.sh          waits while the 1-minute load is MAX_LOAD or more, at most MAX_WAIT
#                              seconds, then goes on with a warning: a late run beats none
#
#   MAX_LOAD   default 300      MAX_WAIT   default 900 (15 minutes)      POLL   default 15
#   LOAD_FILE  test hook: a file with the load instead of the system's
set -euo pipefail
max="${MAX_LOAD:-300}" limit="${MAX_WAIT:-900}" poll="${POLL:-15}"
load() { if [[ -n "${LOAD_FILE:-}" ]]; then cat "$LOAD_FILE"; else sysctl -n vm.loadavg | awk '{print int($2)}'; fi; }
start=$SECONDS now="$(load)"
if (( now < max )); then echo "load $now, below $max: go"; exit 0; fi
echo "load $now, $max or more: waiting up to $((limit / 60)) minutes"
while (( SECONDS - start < limit )); do
    sleep "$poll"
    now="$(load)"
    if (( now < max )); then echo "load $now after $((SECONDS - start)) s: go"; exit 0; fi
done
echo "::warning title=Busy Mac::The load is still $now after $((limit / 60)) minutes; the tests start anyway and may run into timeouts."
