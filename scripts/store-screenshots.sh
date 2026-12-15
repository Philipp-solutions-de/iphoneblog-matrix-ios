#!/usr/bin/env bash
# The App Store screenshots: seven shots on a 6.9" iPhone or a 13" iPad, German, light, articles
# first (docs/app-store.md, "Store listing"). Written to fastlane/screenshots/de-DE, where
# `fastlane ios store_listing` uploads them; Apple sorts them by size into the iPhone and iPad sets.
# Run it once per device: the iPad's files start with "ipad-", and each run replaces only its own.
#
#   scripts/store-screenshots.sh <simulator> <blog-api-url> <blog-web-url> <article-url>
#
# <simulator>       "iPhone 17 Pro Max" (1320 x 2868, Apple's 6.9" size) or "iPad Pro 13-inch (M5)"
#                   (2064 x 2752, Apple's 13" size), portrait: a simulator type, and the run uses
#                   its session slot's own simulator of that type ("iPhone 17 Pro Max (slot 2)",
#                   made on the newest runtime the first time; scripts/simulator.sh), so it never
#                   resets one another run is using. A UDID instead names one simulator, as before.
# <blog-api-url>    serves threads.json, threads/ and links.json, e.g.
#                   https://chat.iphoneblog.de/_iphoneblog/v1/blog
# <blog-web-url>    the blog's app view, e.g. https://www.iphoneblog.de/?app=1
# <article-url>     one public article in the app view, e.g. https://www.iphoneblog.de/<path>/?app=1
#
# The signed-in shots use the store server (scripts/store-homeserver.sh start): the invented demo
# member Lena Hoffmann and a staged German conversation. Its env file is build/store-homeserver.env,
# or the one HOMESERVER_ENV names. Build the app first
# (scripts/build.sh build). The status bar shows 9:41, full battery and Wi-Fi, as Apple's own;
# the in-app push primer counts as shown, so it does not cover the #one room.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
target="$1"; api="$2"; web="$3"; article="$4"
out="$here/fastlane/screenshots/de-DE"
app="$here/build/DerivedData/Build/Products/Debug-iphonesimulator/iphoneblog.app"
id="$("$here/scripts/bundle-id.sh")"
# A simulator slot before the simulator boots, then the slot's simulator of that type
# (scripts/session-slot.sh, scripts/simulator.sh).
. "$here/scripts/session-slot.sh"
. "$here/scripts/simulator.sh"
if [[ "$target" =~ ^[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}$ ]]; then
    simulator_take "store-screenshots.sh" "" "$target" "" ""
else
    simulator_take "store-screenshots.sh" "$target" "" "" "$target"
fi
dev="$sim_device"
[[ -n "$dev" ]] || { echo "store-screenshots.sh: no $target simulator" >&2; exit 1; }

# The iPad set gets its own names, so one run does not replace the other.
prefix=""
if xcrun simctl list devices -j | python3 -c 'import json,sys
u=sys.argv[1]
d=[x for v in json.load(sys.stdin)["devices"].values() for x in v if x["udid"]==u]
sys.exit(0 if d and "iPad" in d[0].get("deviceTypeIdentifier","") else 1)' "$dev"; then
    prefix="ipad-"
fi
mkdir -p "$out"
if [[ -n "$prefix" ]]; then
    rm -f "$out"/ipad-*.png
else
    find "$out" -name '*.png' ! -name 'ipad-*' -delete
fi

xcrun simctl boot "$dev" 2>/dev/null || true
xcrun simctl bootstatus "$dev" -b >/dev/null
xcrun simctl ui "$dev" appearance light
xcrun simctl status_bar "$dev" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
# A fresh install: no settings left from a test run on the same simulator.
xcrun simctl uninstall "$dev" "$id" 2>/dev/null || true
xcrun simctl install "$dev" "$app"
set -a; . "${HOMESERVER_ENV:-$here/build/store-homeserver.env}"; set +a

shoot() { # who tab name [VAR=value ...]
    local who="$1" tab="$2" name="$3"; shift 3
    xcrun simctl terminate "$dev" "$id" 2>/dev/null || true
    local extra=()
    if [[ "$who" == member ]]; then
        extra=(SIMCTL_CHILD_IPHONEBLOG_HOMESERVER="$IPHONEBLOG_TEST_HOMESERVER"
               SIMCTL_CHILD_IPHONEBLOG_DEV_USER="$IPHONEBLOG_TEST_USER"
               SIMCTL_CHILD_IPHONEBLOG_DEV_PASSWORD="$IPHONEBLOG_TEST_PASSWORD"
               SIMCTL_CHILD_IPHONEBLOG_ONE_ALIAS="$IPHONEBLOG_ONE_ALIAS"
               SIMCTL_CHILD_IPHONEBLOG_BLOG_ALIAS="$IPHONEBLOG_BLOG_ALIAS"
               SIMCTL_CHILD_IPHONEBLOG_CHANNEL_ALIAS="$IPHONEBLOG_CHANNEL_ALIAS")
    else
        xcrun simctl keychain "$dev" reset
    fi
    local blog="$web"
    for pair in "$@"; do
        case "$pair" in
            BLOG_WEB=*) blog="${pair#BLOG_WEB=}" ;;
            *) extra+=("SIMCTL_CHILD_$pair") ;;
        esac
    done
    env ${extra[@]+"${extra[@]}"} SIMCTL_CHILD_IPHONEBLOG_BLOG_API="$api" SIMCTL_CHILD_IPHONEBLOG_BLOG_WEB="$blog" \
        SIMCTL_CHILD_IPHONEBLOG_START_TAB="$tab" SIMCTL_CHILD_IPHONEBLOG_NO_PUSH_PROMPT=1 \
        SIMCTL_CHILD_AppleLanguages="(de)" SIMCTL_CHILD_AppleLocale=de_DE \
        xcrun simctl launch "$dev" "$id" -AppleLanguages "(de)" -AppleLocale de_DE -pushPrimerShown YES >/dev/null
    sleep 16
    xcrun simctl io "$dev" screenshot "$out/$prefix$name.png" >/dev/null 2>&1
}

shoot guest  blog 1_artikel
shoot guest  blog 2_artikel-offen "BLOG_WEB=$article"
shoot member blog 3_diskussion "IPHONEBLOG_START_DISCUSSION=$IPHONEBLOG_TEST_ARTICLE_ROOT"
# Für dich before #one: opening the room marks Lena's mention as read, and Für dich would be empty.
shoot member foryou 6_fuer-dich
shoot member chat   4_one
shoot member chat   5_thread "IPHONEBLOG_START_THREAD=$IPHONEBLOG_TEST_CHANNEL_ROOM|$IPHONEBLOG_TEST_CHANNEL_THREAD"
shoot member me     7_ich

xcrun simctl keychain "$dev" reset
xcrun simctl status_bar "$dev" clear
echo "store screenshots: $out"
