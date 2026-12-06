#!/usr/bin/env bash
# Fails when a build carries #two, our own chat views (docs/two.md). #two is compiled only with
# the flag TWO (scripts/build.sh, IPHONEBLOG_TWO=1); Thorsten, 2026-12-06: "All of two code
# should be behind a compiler flag. The code musn't be in the release." fastlane's testflight
# lane runs this between archive and upload, beside check-release-clean.sh.
#   scripts/check-no-two.sh <path to .ipa or .app>
# Swift keeps a type's name in the binary (its metadata and mangled symbols) even in a stripped
# Release build, so a search for #two's type names finds the code if it is there.
set -euo pipefail
target="${1:?usage: check-no-two.sh <ipa|app>}"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
if [[ "$target" == *.ipa ]]; then
    unzip -q "$target" -d "$work"
    app="$(find "$work/Payload" -maxdepth 1 -name '*.app' | head -1)"
else
    app="$target"
fi
[[ -d "$app" ]] || { echo "check-no-two: no app at $target" >&2; exit 2; }

# Types that exist only in #two: OwnChat (timeline, composer, media, threads), its tab and the
# switch between the two sets of views.
names=(OwnChatScreens OwnTimeline OwnRoomScreen OwnComposer OwnMediaImage MediaSender MediaPlayground
       OwnThreadsStore TwoChatTab ChatViewChoice)
found=0
for name in "${names[@]}"; do
    if hits="$(grep -r -a -l "$name" "$app")"; then
        echo "check-no-two: '$name' found in: ${hits//$app\//}; #two must not ship" >&2
        found=1
    fi
done
[[ $found == 0 ]] && echo "check-no-two: no #two code in $(basename "$app")"
exit $found
