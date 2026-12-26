#!/usr/bin/env bash
# Fails when an App Store build carries debug-only code: the simulator-only test gate
# (TestGate.swift, BlogTab.swift) or the UI tests' start link (TestStart, docs/ui-tests.md). The
# markers are in scripts/debug-only-markers.txt. Fails too when the
# TestFlight-only gate for speed reports (MetricsReporter, "rum-gate-v1") is missing. fastlane's beta lane
# runs this between archive and upload.
#   scripts/check-release-clean.sh <path to .ipa or .app>
set -euo pipefail
target="${1:?usage: check-release-clean.sh <ipa|app>}"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
if [[ "$target" == *.ipa ]]; then
    unzip -q "$target" -d "$work"
    app="$(find "$work/Payload" -maxdepth 1 -name '*.app' | head -1)"
else
    app="$target"
fi
# Every file in the bundle: a Debug build keeps the app's code in iphoneblog.debug.dylib, and
# frameworks carry their own binaries.
found=0
markers="$(dirname "$0")/debug-only-markers.txt"
while IFS= read -r marker; do
    [[ -z "$marker" || "$marker" == \#* ]] && continue
    if (( ${#marker} < 16 )); then
        echo "check-release-clean: marker '$marker' is under 16 bytes; Swift keeps it inside the code, where grep can't see it" >&2
        found=1
        continue
    fi
    if hits="$(grep -r -a -l "$marker" "$app")"; then
        echo "check-release-clean: '$marker' found in: ${hits//$app\//}; a debug-only path must not ship" >&2
        found=1
    fi
done < "$markers"
# The speed reports may only leave TestFlight builds (GDPR): the gate in MetricsReporter must be
# compiled in, or an App Store copy of this binary would report.
if ! grep -r -a -q "rum-gate-v1" "$app"; then
    echo "check-release-clean: the TestFlight-only gate for speed reports (rum-gate-v1) is missing" >&2
    found=1
fi
# A build without direct messages (DIRECT_MESSAGES="off" in brand/, hub#234) holds none of their
# words and none of the names they have on the server. Only words that Element X's own
# translations, which every build carries, do not have.
if grep -q 'directMessages = false' "$(dirname "$0")/../App/Generated/Brand.swift" 2>/dev/null; then
    for word in "iphoneblog.dm" "IPHONEBLOG.DM_" "Anfrage schreiben" "Anfrage angenommen" "Anfragen empfangen"; do
        if hits="$(grep -r -a -l -- "$word" "$app")"; then
            echo "check-release-clean: '$word' found in: ${hits//$app\//}; this build has direct messages turned off" >&2
            found=1
        fi
    done
fi
# Release builds must not weaken App Transport Security with NSAllowsLocalNetworking.
if plutil -convert xml1 -o - "$app/Info.plist" 2>/dev/null | grep -q "NSAllowsLocalNetworking"; then
    echo "check-release-clean: NSAllowsLocalNetworking found in Info.plist; Release must keep strict ATS" >&2
    found=1
fi
[[ $found == 0 ]] && echo "check-release-clean: no test-gate path or test start link, strict ATS, speed-report gate present in $(basename "$app")"
exit $found
