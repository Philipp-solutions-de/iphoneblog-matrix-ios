#!/usr/bin/env bash
# The cross-client read test (hub#54, "if the user has seen it, it's seen"), on one throwaway
# Synapse on this Mac, never the hosted chats:
#   1. the web's half (chat-web dev/test-read-state.mjs): a thread read with the app's receipt
#      shows read on the web; a thread read with the web's code leaves the receipt and the counts
#      the app reads at read; an article read on the web clears the room's count;
#   2. the app's half (Tests/UITests/CrossClientReadUITests): a thread read on the web shows read
#      in Für dich, its badge and the #one badge; a thread read in the app leaves the receipt the
#      web reads.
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

echo "== app: CrossClientReadUITests"
TEST_RUNNER_IPHONEBLOG_CROSS_CLIENT=1 UI_ONLY="${UI_ONLY:-CrossClientReadUITests}" scripts/build.sh ui
