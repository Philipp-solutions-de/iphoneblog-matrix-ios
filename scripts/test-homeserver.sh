#!/usr/bin/env bash
# The test server: scripts/homeserver.sh test (port 8008, TEST_HOMESERVER_PORT; build/synapse;
# env in build/test-homeserver.env). Kept so the workflows, README and older notes still work.
#
#   scripts/test-homeserver.sh start|stop
exec "$(dirname "$0")/homeserver.sh" test "${1:-start}"
