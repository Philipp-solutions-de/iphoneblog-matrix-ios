#!/usr/bin/env bash
# Tests for crash-reports.sh, in a folder of its own. Runs in "Test the choice" and by hand.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
now="$(date +%s)"
# macOS's date, else Linux's: CI runs this on Linux.
stamp() { date -r "$1" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$1" +%Y%m%d%H%M.%S; }
report() { mkdir -p "$tmp/from/$(dirname "$1")"; echo x > "$tmp/from/$1"; touch -t "$(stamp $((now - $2)))" "$tmp/from/$1"; }
report "iphoneblog-early.ips" 5000      # 83 minutes ago, in a job of 90
report "Other App-late.ips" 60
report "iphoneblog-before.ips" 9000     # before the job
report "notes.txt" 60
out="$(REPORTS="$tmp/from" "$here/crash-reports.sh" $((now - 5400)) "$tmp/out")"
ok "a crash early in a long job is kept" '[[ -f "$tmp/out/iphoneblog-early.ips" ]]'
ok "another program's too, a space in its name" '[[ -f "$tmp/out/Other App-late.ips" ]]'
ok "one from before the job is not" '[[ ! -e "$tmp/out/iphoneblog-before.ips" ]]'
ok "nothing but reports" '[[ ! -e "$tmp/out/notes.txt" ]]'
ok "the app's crash is a warning, once" '[[ "$(grep -c "^::warning.*iphoneblog-early.ips" <<<"$out")" == 1 && "$(grep -c "^::warning" <<<"$out")" == 1 ]]'
ok "no folder: no failure" 'REPORTS="$tmp/none" "$here/crash-reports.sh" "$now" "$tmp/out2" >/dev/null 2>&1'
ok "no start time: the last hours" 'REPORTS="$tmp/from" "$here/crash-reports.sh" "" "$tmp/out3" >/dev/null 2>&1 && [[ -f "$tmp/out3/iphoneblog-early.ips" ]]'
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
