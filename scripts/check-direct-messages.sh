#!/usr/bin/env bash
# Direct messages are in the build or not (DIRECT_MESSAGES in brand/, hub#234). "off" holds none of
# their words and none of the names they have on the server, "on" holds all of them: a build that
# lost them by mistake would show nothing, just as one whose server says they are off. Only words
# that Element X's own translations, which every build carries, do not have.
# check-release-clean.sh runs this before an upload, and build.sh build-for-testing on every test
# build: a word that a new text replaced then fails its pull request, not the upload after it.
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
for word in "iphoneblog.dm" "IPHONEBLOG.DM_" "Kontaktanfrage senden" "Anfrage angenommen" "Anfragen empfangen"; do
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
