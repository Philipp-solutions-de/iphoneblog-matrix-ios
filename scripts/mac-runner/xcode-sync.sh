#!/usr/bin/env bash
# Install or remove the Mac Studio's LaunchAgent de.iphoneblog.xcode-sync, which runs
# copy-xcode.sh every hour and at login, so the MacBook Pro's Xcode and iOS runtime follow the
# Studio's without anyone remembering (docs/mac-runner.md, "Xcode"). Run it on the Mac Studio as
# Thorsten, without sudo: the agent needs his ssh key and his sudo on the target.
#
#   scripts/mac-runner/xcode-sync.sh mbp         # install, or update after a change
#   scripts/mac-runner/xcode-sync.sh --remove
#
# A second run with nothing changed changes nothing.
set -euo pipefail
label=de.iphoneblog.xcode-sync
dir="$HOME/Library/Application Support/xcode-sync"
plist="$HOME/Library/LaunchAgents/$label.plist"
logfile="$HOME/Library/Logs/xcode-sync.log"
here="$(cd "$(dirname "$0")" && pwd)"
target="gui/$(id -u)"

if [[ "${1:-}" == --remove ]]; then
    launchctl bootout "$target/$label" 2>/dev/null || true
    rm -f "$plist"; rm -rf "$dir"
    echo "$label removed (log kept: $logfile)"; exit 0
fi
host="${1:?usage: $0 <ssh host> | --remove}"
[[ "$(id -u)" != 0 ]] || { echo "Run it as yourself, not with sudo." >&2; exit 1; }

mkdir -p "$dir" "$(dirname "$plist")" "$(dirname "$logfile")"
changed=no
cmp -s "$here/copy-xcode.sh" "$dir/copy-xcode.sh" || changed=yes
install -m 755 "$here/copy-xcode.sh" "$dir/copy-xcode.sh"

# LowPriorityIO: a copy reads Xcode and an 8 GB image and should not slow Thorsten's own work.
cat > "$plist.new" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$dir/copy-xcode.sh</string><string>$host</string></array>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>3600</integer>
  <key>LowPriorityIO</key><true/>
  <key>StandardOutPath</key><string>$logfile</string>
  <key>StandardErrorPath</key><string>$logfile</string>
</dict>
</plist>
EOF
if cmp -s "$plist.new" "$plist"; then rm -f "$plist.new"; else mv "$plist.new" "$plist"; changed=yes; fi

if ! launchctl print "$target/$label" >/dev/null 2>&1; then
    launchctl bootstrap "$target" "$plist"; echo "$label installed: copy-xcode.sh $host every hour, log $logfile"
elif [[ "$changed" == yes ]]; then
    launchctl bootout "$target/$label"
    for _ in 1 2 3 4 5; do launchctl print "$target/$label" >/dev/null 2>&1 || break; sleep 1; done
    launchctl bootstrap "$target" "$plist"; echo "$label updated"
else
    echo "$label unchanged"
fi
