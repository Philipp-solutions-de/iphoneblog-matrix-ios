#!/usr/bin/env bash
# The cross-client read test (hub#54, "if the user has seen it, it's seen"), on one throwaway
# Synapse on this Mac, never the hosted chats:
#   1. the web's half (chat-web dev/test-read-state.mjs): a thread read with the app's receipt
#      shows read on the web; a thread read with the web's code leaves the receipt and the counts
#      the app reads at read; an article read on the web clears the room's count;
#   2. the app's half (Tests/UITests/CrossClientReadUITests): a thread read on the web shows read
#      in Für dich, its badge and the #one badge; a thread read in the app leaves the receipt the
#      web reads.
#   3. a room and a thread inside it (C42, C43 of the case table, ios#551), both directions. Each
#      client reads the room, and the thread stays new on the other; then the thread, and it goes
#      there too, within 10 s. The app's half is in CrossClientReadUITests, with the web's receipts
#      sent as REST calls; the web's half is chat-web dev/test-red-dots.mjs, with the app's. Both
#      send and expect the same: "main" for the room, the root for the thread, never an unthreaded
#      one. A checkout without the web's half fails the run at its end, after everything else ran.
#
# The web's half of 3, chat-web dev/test-red-dots.mjs, is called like its test-read-state.mjs:
#   arguments    none
#   environment  HS                    the test homeserver, http://127.0.0.1:<port>
#                USER_ME, PASSWORD     the reader, whom both clients sign in as
#                USER2, PASSWORD2      the member who writes
#   does         makes its own room and thread with these accounts, and leaves no process behind
#   prints       one line per check on standard output, with the case number (C42, C43)
#   exit code    0: every check passed. 1: a check failed. 2: it could not run (no server, no
#                sign-in). Anything but 0 ends this script at once with that code.
# This script itself: 0 all passed, 2 nothing could run, 1 a check failed or the web's half is
# missing from WEB, any other code is build.sh's.
#
#   WEB=~/localprojects/iphoneblog-chat-web scripts/cross-client-read.sh
#
# WEB is a checkout of iphoneblog-chat-web with its node_modules (npm ci). Run it under the
# build lock like any UI test run (AGENTS.md, "Simulators").
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
web="${WEB:-$HOME/localprojects/iphoneblog-chat-web}"
[[ -f "$web/dev/test-read-state.mjs" ]] || { echo "cross-client-read: no dev/test-read-state.mjs in $web (WEB=…)" >&2; exit 2; }
cd "$here"

scripts/test-homeserver.sh start
trap 'scripts/test-homeserver.sh stop' EXIT
set -a
# shellcheck disable=SC1091
source build/test-homeserver.env
set +a

echo "== web: dev/test-read-state.mjs"
HS="$IPHONEBLOG_TEST_HOMESERVER" USER_ME="$IPHONEBLOG_TEST_USER" PASSWORD="$IPHONEBLOG_TEST_PASSWORD" \
    USER2="$IPHONEBLOG_TEST_USER2" PASSWORD2="$IPHONEBLOG_TEST_PASSWORD2" \
    node "$web/dev/test-read-state.mjs" 2>/dev/null

missing=
if [[ -f "$web/dev/test-red-dots.mjs" ]]; then
    echo "== web: dev/test-red-dots.mjs"
    HS="$IPHONEBLOG_TEST_HOMESERVER" USER_ME="$IPHONEBLOG_TEST_USER" PASSWORD="$IPHONEBLOG_TEST_PASSWORD" \
        USER2="$IPHONEBLOG_TEST_USER2" PASSWORD2="$IPHONEBLOG_TEST_PASSWORD2" \
        node "$web/dev/test-red-dots.mjs" 2>/dev/null
else
    missing=1
fi

echo "== app: CrossClientReadUITests"
UI_ONLY="${UI_ONLY:-CrossClientReadUITests}" scripts/build.sh ui

if [[ -n "$missing" ]]; then
    echo "cross-client-read: the web's half of C42 did not run, no dev/test-red-dots.mjs in $web" >&2
    exit 1
fi
