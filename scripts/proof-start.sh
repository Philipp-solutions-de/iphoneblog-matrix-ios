#!/bin/bash
# A made-up server part for the rehearsal: the plain test server, without accounts dm1….
echo "SHOULD-NOT-BE-SEEN on stdout"; echo "SHOULD-NOT-BE-SEEN on stderr" >&2
echo seed > "$2/step"; cd "$1"; scripts/homeserver.sh test start
{ cat build/test-homeserver.env; echo "IPHONEBLOG_TEST_DM_PASSWORD=x"; echo "TEST_RUNNER_IPHONEBLOG_TEST_DM_PASSWORD=x"; } > build/dm.env
echo "SHOULD-NOT-BE-SEEN at the end"
