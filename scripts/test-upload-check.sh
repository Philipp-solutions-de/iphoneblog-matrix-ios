#!/usr/bin/env bash
# Tests for the checks between archive and upload (check-release-clean.sh, check-direct-messages.sh,
# check-no-two.sh): a clean app passes, and each thing that must not ship, or must not be missing,
# stops the upload. Made-up apps, a second. build.sh build-for-testing runs it (it needs plutil, so
# a Mac), and by hand: scripts/test-upload-check.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:?}"' EXIT
fails=0
mkdir -p "$tmp/scripts" "$tmp/App/Generated"
cp "$here/check-release-clean.sh" "$here/check-direct-messages.sh" "$here/check-no-two.sh" "$here/debug-only-markers.txt" "$tmp/scripts/"
names=("iphoneblog.dm" "IPHONEBLOG.DM_" "de.iphoneblog.dm_accepted" "de.iphoneblog.dm_settings" "profile.dm.waiting")

# app <direct messages: true|false> <text in the binary…> : a made-up app at $tmp/a.app
app() {
    echo "    static let directMessages = $1" > "$tmp/App/Generated/Brand.swift"; shift
    rm -rf "${tmp:?}/a.app"; mkdir -p "$tmp/a.app/PlugIns/X.appex"
    printf '\0%s\0' "$@" > "$tmp/a.app/iphoneblog"
    echo '<?xml version="1.0"?><plist version="1.0"><dict/></plist>' > "$tmp/a.app/Info.plist"
}
# check <description> <want exit> <text the output must hold> [script]
check() {
    "$tmp/scripts/${4:-check-release-clean.sh}" "$tmp/a.app" > "$tmp/out" 2>&1
    local got=$?
    if [[ "$got" == "$2" ]] && grep -qF -- "$3" "$tmp/out"; then echo "ok    $1"
    else echo "FAIL  $1 (exit $got)"; sed 's/^/      /' "$tmp/out"; fails=$((fails + 1)); fi
}
gate="rum-gate-v1: off"

app true "$gate" "${names[@]}"; check "direct messages on, all there: passes" 0 "no test-gate path"
app false "$gate"; check "direct messages off, none there: passes" 0 "no test-gate path"
for name in "${names[@]}"; do
    app false "$gate" "$name"; check "off, but '$name' is in it" 1 "turned off"
done
# Two of the names are part of others: only a build without any of those lacks them.
for name in "${names[@]}"; do
    rest=(); for other in "${names[@]}"; do [[ "$other" == *"$name"* ]] || rest+=("$other"); done
    app true "$gate" "${rest[@]}"; check "on, but '$name' is missing" 1 "'$name' not found"
done
app true "$gate" "${names[@]}"; rm "$tmp/App/Generated/Brand.swift"; check "nobody knows whether they are in" 1 "does not say whether"
app true "${names[@]}"; check "the gate for speed reports is missing" 1 "rum-gate-v1"
while IFS= read -r marker; do
    [[ -z "$marker" || "$marker" == \#* ]] && continue
    app true "$gate" "${names[@]}"; printf '%s' "$marker" > "$tmp/a.app/PlugIns/X.appex/X"
    check "debug-only: $marker" 1 "'$marker' found in: PlugIns/X.appex/X"
done < "$tmp/scripts/debug-only-markers.txt"
app true "$gate" "${names[@]}"
echo '<?xml version="1.0"?><plist version="1.0"><dict><key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict></dict></plist>' > "$tmp/a.app/Info.plist"
check "network rules weakened" 1 "NSAllowsLocalNetworking"
app true "$gate"; check "no #two: passes" 0 "no #two code" check-no-two.sh
app true "$gate" "xOwnTimelinex"; check "#two is in it" 1 "'OwnTimeline' found" check-no-two.sh

[[ $fails == 0 ]] && echo "test-upload-check: all good" || { echo "test-upload-check: $fails failed" >&2; exit 1; }
