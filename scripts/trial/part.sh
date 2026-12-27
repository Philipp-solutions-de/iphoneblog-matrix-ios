#!/usr/bin/env bash
# part.sh <name> <list> [repeats]: one part of the trial; keeps its log, pictures and the app's own log
set -uo pipefail
set -a; . build/test-homeserver.env; set +a
UI_REPEAT="${3:-}" UI_TESTS_FILE="$2" scripts/build.sh ui; rc=$?
mkdir -p "build/trial/$1"; cp build/ui.log "build/trial/$1/ui.log" || true
(( rc == 0 )) || scripts/failure-shots.sh build/ui.xcresult "build/trial/$1/shots" || true
udid="$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; d=[x["udid"] for v in json.load(sys.stdin)["devices"].values() for x in v]; print(d[0] if len(d)==1 else "")')"
[[ -z "$udid" ]] || xcrun simctl spawn "$udid" log show --last 6m --style compact \
    --predicate 'process == "iphoneblog" AND (subsystem CONTAINS[c] "pasteboard" OR subsystem CONTAINS[c] "iphoneblog" OR eventMessage CONTAINS[c] "paste" OR eventMessage CONTAINS[c] "itemProvider")' \
    > "build/trial/$1/app.log" 2>&1 || true
exit $rc
