#!/usr/bin/env bash
# The App Store screenshots' server: scripts/homeserver.sh store (port 8018, server name
# iphoneblog.de, build/store-synapse; env in build/store-homeserver.env, which
# scripts/store-screenshots.sh reads). Kept so docs/app-store.md's steps still work.
#
#   scripts/store-homeserver.sh start|stop
exec "$(dirname "$0")/homeserver.sh" store "${1:-start}"
