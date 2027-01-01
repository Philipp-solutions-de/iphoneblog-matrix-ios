#!/usr/bin/env bash
# NEVER MERGE. Each test of build/ui-shard.txt ten times, in an xcodebuild of its own, on a fresh
# test server, without a second try for a red one (ios#643: how steady the core paths are).
# Every try counts, and a red one does not stop the rest. Red at the end when one was red.
set -uo pipefail
n=0 bad=0
# The iPad's path last: its simulator takes the iPhone's place.
while read -r test <&3; do
    [[ -n "$test" ]] || continue
    n=$((n + 1)); echo "tenfold: start $test $(date -u +%FT%TZ)"
    if (( n > 1 )); then
        scripts/test-homeserver.sh stop || true
        scripts/test-homeserver.sh start || { echo "tenfold: no test server for $test"; bad=1; continue; }
    fi
    set -a; . build/test-homeserver.env; set +a
    echo "$test" > build/tenfold.txt
    rc=0
    if [[ "$test" == UITests/MediathekUITests/* ]]; then
        scripts/mac-runner/shutdown-simulator.sh
        ( export DEVICE_TYPE="iPad Pro 11-inch (M5)" SHARD=tenfold-ipad DEVICE_NAME="iPad (${DEVICE_NAME:-ci})"
          r=0; RESULT_NAME="tenfold-$n" UI_REPEAT=10 UI_TESTS_FILE=build/tenfold.txt scripts/build.sh ui || r=$?
          scripts/mac-runner/shutdown-simulator.sh; exit "$r" ) || rc=$?
    else
        RESULT_NAME="tenfold-$n" UI_REPEAT=10 UI_TESTS_FILE=build/tenfold.txt scripts/build.sh ui || rc=$?
    fi
    echo "tenfold: end $test rc $rc $(date -u +%FT%TZ)"
    if (( rc != 0 )); then
        bad=1
        # The steps before each red try, for the job's log: nothing else of it is read.
        grep -aE -B 60 "Test Case .*failed \(" "build/tenfold-$n.log" | tail -n 250 || tail -n 60 "build/tenfold-$n.log"
    fi
done 3< <(grep -v '/MediathekUITests/' build/ui-shard.txt; grep '/MediathekUITests/' build/ui-shard.txt)
exit "$bad"
