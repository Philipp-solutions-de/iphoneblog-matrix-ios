#!/usr/bin/env bash
# The test homeserver (homeserver.sh test) with the chat server's own module for direct messages, for
# DirectMessagesServerUITests (.github/workflows/direct-messages.yml).
#
#   DM_SERVER=<secret> scripts/dm-homeserver.sh start     env in build/dm.env
#
# **The module is private and this repository is public.** DM_SERVER is a tar archive in base64 with the
# module, its settings and the accounts for the tests. Nothing of it may be seen, so whatever
# its start prints stays in a file, this script says only how far it came, and the archive is deleted as
# soon as the server runs. What the private part can say here is one date (`state`) and one word (`step`).
# Exit 3: there is no secret here. Stop it with homeserver.sh test stop.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${1:-}" == start ]] || { echo "usage: DM_SERVER=… $0 start" >&2; exit 2; }
[[ -n "${DM_SERVER:-}" ]] || { echo "dm-homeserver.sh: no DM_SERVER, so no server with direct messages"; exit 3; }

private="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dm.XXXXXX")"
trap 'rm -rf "$private"' EXIT
said() { # file, pattern: its first line if that is all it says
    local line; line="$(head -1 "$private/$1" 2>/dev/null || true)"
    [[ "$line" =~ ^$2$ ]] && echo "$line" || echo unknown
}
base64 -d <<<"$DM_SERVER" 2>/dev/null | tar -xf - -C "$private" 2>/dev/null ||
    { echo "::error title=Direct messages::the stored server part cannot be unpacked; store it again"; exit 1; }
unset DM_SERVER
state="$(said state '20[0-9]{2}-[0-9]{2}-[0-9]{2}')"
echo "dm-homeserver.sh: the stored server part is from $state"
[[ -z "${GITHUB_OUTPUT:-}" ]] || echo "state=$state" >> "$GITHUB_OUTPUT"
mkdir -p build
if ! bash "$private/start.sh" "$PWD" "$private" >"$private/log" 2>&1 </dev/null; then
    echo "::error title=Direct messages::the server did not start (step: $(said step '[a-z]{1,20}')); no test ran"
    exit 1
fi
echo "dm-homeserver.sh: the server with direct messages runs"
