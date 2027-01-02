#!/usr/bin/env bash
# The App Store screenshots: seven shots on a 6.9" iPhone, four on a 6.3" iPhone, four on a 13"
# iPad, German, light, articles first (docs/app-store.md, "Store listing"). Written to
# fastlane/screenshots/de-DE, where `fastlane ios store_listing` uploads them; Apple sorts them by
# size into its sets. Run it once per device: the 6.3" files start with "6.3-", the iPad's with
# "ipad-", and each run replaces only its own. STORE_SHOTS="1 2 7" takes fewer.
#
#   scripts/store-screenshots.sh <simulator> <blog-api-url> <blog-web-url> <article-url>
#
# <simulator>       "iPhone 17 Pro Max" (1320 x 2868, Apple's 6.9" size), "iPhone 17 Pro" (1206 x
#                   2622, 6.3") or "iPad Pro 13-inch (M5)" (2064 x 2752, Apple's 13" size),
#                   portrait: a simulator type, and the run uses
#                   its session slot's own simulator of that type ("iPhone 17 Pro Max (slot 2)",
#                   made on the newest runtime the first time; scripts/simulator.sh), so it never
#                   resets one another run is using. A UDID instead names one simulator, as before.
# <blog-api-url>    the live blog API, e.g. https://chat.iphoneblog.de/_iphoneblog/v1/blog: its list of
#                   articles is copied and served locally with every member's trace removed
#                   (scripts/store-blog-api.py, V15), so no real reader's name or comment shows.
# <blog-web-url>    the blog's app view, e.g. https://www.iphoneblog.de/?app=1. The shots show it
#                   without its #one posts, which a signed-out reader sees with a PREVIEW
#                   watermark and the subscription text (store-blog-api.py, #516).
# <article-url>     one public article in the app view, e.g. https://www.iphoneblog.de/<path>/?app=1
#
# The signed-in shots use the store server (scripts/store-homeserver.sh start): the invented demo
# member Lena Hoffmann and a staged German conversation. Its env file is build/store-homeserver.env,
# or the one HOMESERVER_ENV names. Build the live app first (`IPHONEBLOG_APP=live
# scripts/configure.sh`, then scripts/build.sh build): the iPad's status bar shows the app's name,
# and the beta's is "iPhoneBlog β". The status bar shows 9:41, full battery and Wi-Fi, as Apple's own;
# the in-app push primer counts as shown, so it does not cover the #one room.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
target="$1"; live_api="$2"; web="$3"; article="$4"
out="$here/fastlane/screenshots/de-DE"
app="$here/build/DerivedData/Build/Products/Debug-iphonesimulator/iphoneblog.app"
id="$("$here/scripts/bundle-id.sh")"
# The live app only: iPadOS writes the app's name into the status bar, and no status bar override
# changes it (#516).
live_id="$(sed -n 's/^BUNDLE_ID="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$here/brand/live.env")"
built_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist" 2>/dev/null || true)"
if [[ "$built_id" != "$live_id" || "$id" != "$live_id" ]]; then
    echo "store-screenshots.sh: build the live app first (IPHONEBLOG_APP=live scripts/configure.sh, scripts/build.sh build); found ${built_id:-no app}" >&2
    exit 1
fi
# The store server's demo member and staged posts (scripts/store-seed.py).
set -a; . "${HOMESERVER_ENV:-$here/build/store-homeserver.env}"; set +a
# Every shot, signed out too, talks to this local server only, never to the brand's own chat
# server (the live app's default is the real one, #516).
case "$IPHONEBLOG_TEST_HOMESERVER" in
    http://127.0.0.1:*|http://localhost:*|http://\[::1\]:*) ;;
    *) echo "store-screenshots.sh: the chat server must be a local store server, not ${IPHONEBLOG_TEST_HOMESERVER:-unset}" >&2; exit 1 ;;
esac
# The articles without any member: a local copy of the live list (scripts/store-blog-api.py).
api_port="${STORE_BLOG_API_PORT:-8794}"
python3 -I "$here/scripts/store-blog-api.py" "$live_api" "$here/build/store-blog-api" "$api_port" "$web" &
api_pid=$!
trap 'kill "$api_pid" 2>/dev/null || true' EXIT
api="http://127.0.0.1:$api_port"
for _ in $(seq 1 50); do curl -sf "$api/threads.json" >/dev/null && break; sleep 0.2; done
curl -sf "$api/threads.json" >/dev/null || { echo "store-screenshots.sh: the local blog api did not start" >&2; exit 1; }
# The blog's front page without its #one posts (store-blog-api.py).
web="$api/blog.html"
curl -sf "$web" >/dev/null || { echo "store-screenshots.sh: no blog.html from the local blog api" >&2; exit 1; }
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

# Each size gets its own names, so one run does not replace another's, and the shots that sit
# right on it (docs/app-store.md): on the iPad the start tabs for 3, 5 and 6 land on the wrong
# page, and the 6.3" iPhone scrolls the discussion and #one a little too far. The thread (5) is
# left out there too: its replies wrap onto more lines on that screen, so the thread is taller
# than the screen and opens scrolled, with the header cutting the first avatar. This script only
# launches the app and cannot scroll it.
kind="$(xcrun simctl list devices -j | python3 -c 'import json,sys
u=sys.argv[1]
d=[x for v in json.load(sys.stdin)["devices"].values() for x in v if x["udid"]==u]
t=d[0].get("deviceTypeIdentifier","") if d else ""
print("ipad" if "iPad" in t else "6.3" if t.endswith("iPhone-17-Pro") else "6.9")' "$dev")"
case "$kind" in
    ipad) prefix="ipad-"; shots="${STORE_SHOTS:-1 2 4 7}" ;;
    6.3)  prefix="6.3-";  shots="${STORE_SHOTS:-1 2 6 7}" ;;
    *)    prefix="";      shots="${STORE_SHOTS:-1 2 3 4 5 6 7}" ;;
esac
mkdir -p "$out"
if [[ -n "$prefix" ]]; then
    rm -f "$out/$prefix"*.png
else
    find "$out" -name '[0-9]_*.png' -delete
fi

xcrun simctl boot "$dev" 2>/dev/null || true
xcrun simctl bootstatus "$dev" -b >/dev/null
xcrun simctl ui "$dev" appearance light
xcrun simctl status_bar "$dev" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
# A fresh install: no settings left from a test run on the same simulator.
xcrun simctl uninstall "$dev" "$id" 2>/dev/null || true
xcrun simctl install "$dev" "$app"

shoot() { # who tab name [VAR=value ...]
    local who="$1" tab="$2" name="$3"; shift 3
    [[ " $shots " == *" ${name%%_*} "* ]] || return 0
    xcrun simctl terminate "$dev" "$id" 2>/dev/null || true
    local extra=(SIMCTL_CHILD_IPHONEBLOG_HOMESERVER="$IPHONEBLOG_TEST_HOMESERVER")
    echo "store-screenshots: $prefix$name ($who), chat server $IPHONEBLOG_TEST_HOMESERVER"
    if [[ "$who" == member ]]; then
        extra+=(SIMCTL_CHILD_IPHONEBLOG_DEV_USER="$IPHONEBLOG_TEST_USER"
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
