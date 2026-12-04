#!/usr/bin/env bash
# Our own conversation views (App/Sources/OwnChat/) must stay free of Element X's code: no
# import of ChatKit or Compound, and no Element types by name. That is the point of #two
# (docs/architecture.md, "#two: our own chat views"). Run by scripts/build.sh test.
set -euo pipefail
cd "$(dirname "$0")/.."

dir=App/Sources/OwnChat
[[ -d "$dir" ]] || { echo "check-ownchat-clean: no $dir" >&2; exit 1; }

# Imports of Element's frameworks, and the names of Element X and ChatKit types and modules.
pattern='^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+(ChatKit|Compound|ElementX)\b|\b(ChatKit[A-Za-z]*|Compound[A-Za-z]*|ElementX[A-Za-z]*|ElementXChatScreens|TimelineController|TimelineViewModel|RoomScreenViewModel|ComposerToolbar|TimelineItemProxy|RoomProxy|JoinedRoomProxy|TimelineProxy)\b'

if hits=$(grep -rnE --include='*.swift' "$pattern" "$dir"); then
    echo "check-ownchat-clean: Element code in $dir:" >&2
    echo "$hits" >&2
    exit 1
fi
echo "check-ownchat-clean: OK"
