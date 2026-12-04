#!/usr/bin/env bash
# Fails when a framework the app embeds has the name of one of iOS's own (public or private).
# A test run puts the products folder on __XPC_DYLD_FRAMEWORK_PATH, so system processes started
# for the app (the photo picker, share sheets) load our framework in place of iOS's: our
# "ChatKit" shadowed iOS's private ChatKit, and PhotosPicker died at launch (2026-12-04).
#
#   scripts/check-framework-names.sh <path to iphoneblog.app>
#
# Reads the newest installed iOS simulator runtime; without one it says so and passes.
set -euo pipefail

app="${1:?usage: $0 <app bundle>}"
[[ -d "$app/Frameworks" ]] || { echo "check-framework-names: no Frameworks in $app"; exit 0; }

runtime="$(xcrun simctl list runtimes -j 2>/dev/null | python3 -I -c '
import json, sys
runtimes = [r for r in json.load(sys.stdin).get("runtimes", []) if r.get("platform") == "iOS" and r.get("isAvailable")]
runtimes.sort(key=lambda r: [int(p) for p in r.get("version", "0").split(".")])
print(runtimes[-1]["bundlePath"] if runtimes else "")
')"
root="$runtime/Contents/Resources/RuntimeRoot"
if [[ -z "$runtime" || ! -d "$root" ]]; then
    echo "check-framework-names: no iOS simulator runtime found, nothing to compare"
    exit 0
fi

clash=0
for framework in "$app"/Frameworks/*.framework; do
    name="$(basename "$framework")"
    for dir in System/Library/Frameworks System/Library/PrivateFrameworks; do
        if [[ -d "$root/$dir/$name" ]]; then
            echo "check-framework-names: $name is also iOS's own ($dir/$name); give ours another name" >&2
            clash=1
        fi
    done
done
(( clash == 0 )) && echo "check-framework-names: no embedded framework shares a name with iOS's"
exit "$clash"
