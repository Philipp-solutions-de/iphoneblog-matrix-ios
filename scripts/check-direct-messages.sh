#!/usr/bin/env bash
# Direct messages are in the build or not (DIRECT_MESSAGES in brand/, hub#234). "off" holds none of
# their names, "on" holds all of them: a build that lost them by mistake would show nothing, just as
# one whose server says they are off. Only names no member reads, on the server and for UI tests: a
# button's text changes, and the beta upload of 2026-12-28 stopped on one that had. 16 bytes or more,
# or part of such a literal: Swift keeps shorter ones inside the code (debug-only-markers.txt).
# check-release-clean.sh runs this before an upload, and build.sh build-for-testing on every test
# build: a name that is gone then fails its pull request, not the upload after it.
#   scripts/check-direct-messages.sh <path to .app>
set -euo pipefail
app="${1:?usage: check-direct-messages.sh <app>}"
found=0
switch="$(sed -n 's/.*directMessages = //p' "$(dirname "$0")/../App/Generated/Brand.swift" 2>/dev/null || true)"
case "$switch" in
    true|false) ;;
    *) echo "check-direct-messages: App/Generated/Brand.swift does not say whether direct messages are built in" >&2; found=1 ;;
esac
# Without the unit tests a test build carries: they hold the same words.
for word in "iphoneblog.dm" "IPHONEBLOG.DM_" "de.iphoneblog.dm_accepted" "de.iphoneblog.dm_settings" "profile.dm.waiting"; do
    hits="$(grep -r -a -l --exclude-dir='*.xctest' -- "$word" "$app" || true)"
    if [[ "$switch" == false && -n "$hits" ]]; then
        echo "check-direct-messages: '$word' found in: ${hits//$app\//}; this build has direct messages turned off" >&2
        found=1
    elif [[ "$switch" == true && -z "$hits" ]]; then
        echo "check-direct-messages: '$word' not found; this build has direct messages turned on" >&2
        found=1
    fi
done
exit $found
