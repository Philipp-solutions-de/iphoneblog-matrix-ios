#!/usr/bin/env bash
# Keep another runner Mac's Xcode and iOS simulator runtime in step with this Mac's, over ssh
# (docs/mac-runner.md, "Xcode"). Runs on the Mac Studio as Thorsten: every hour from the
# LaunchAgent de.iphoneblog.xcode-sync (installed by xcode-sync.sh), or by hand:
#
#   scripts/mac-runner/copy-xcode.sh mbp
#
# Why a copy: the MacBook Pro's App Store updates Xcode, but `xcodebuild -downloadPlatform iOS`
# fails there as root ("DVTDownloadable: Download Failed"), so without the matching runtime its
# runners stay offline (a day and a half from 2026-12-18). The target needs passwordless sudo for
# its admin user. Then de.iphoneblog.ci-runner.xcode on the target accepts the licence, runs first
# launch and starts the runners (through the power switch on a laptop).
#
# Every step checks first, so a run with both Macs in step only reads. It waits, and exits 0,
# while the target is not reachable (away from home), somebody uses this Mac, the target has a
# newer Xcode than this Mac (this Mac's App Store catches up), or a job runs there (Xcode is
# replaced only between jobs; an older 27.x keeps working meanwhile).
set -euo pipefail
host="${1:?usage: $0 <ssh host>}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
log() { echo "$(date '+%F %T') $host: $*"; }
remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" "$@"; }

# This Mac in use: studio-switch.sh leaves this file while it holds the runners. A copy reads
# Xcode and an 8 GB runtime image from disk, which a game should not share.
if [[ -f "/Library/Application Support/ci-runner/game-stopped" ]]; then
    log "this Mac is in use, later"; exit 0
fi

version="$(defaults read /Applications/Xcode.app/Contents/version.plist CFBundleShortVersionString)"
sdk="$(xcodebuild -showsdks | sed -nE 's/.*-sdk iphonesimulator([0-9.]+).*/\1/p' | tail -1)"

# One ssh round for the whole state: Xcode version, a runner there, Xcode ready, a job running,
# then the runtimes.
state="$(remote "
    defaults read /Applications/Xcode.app/Contents/version.plist CFBundleShortVersionString 2>/dev/null || echo none
    [ -f /Library/LaunchDaemons/de.iphoneblog.ci-runner.xcode.plist ] && echo runner || echo no-runner
    [ -f '/Library/Application Support/ci-runner/xcode-ready' ] && echo ready || echo not-ready
    pgrep -f 'Runner\.Worker' >/dev/null 2>&1 && echo job || echo idle
    DEVELOPER_DIR=$DEVELOPER_DIR xcrun simctl list runtimes 2>/dev/null || true" 2>/dev/null)" \
    || { log "not reachable, later"; exit 0; }
there="$(sed -n 1p <<<"$state")"
runner="$(sed -n 2p <<<"$state")"
ready="$(sed -n 3p <<<"$state")"
job="$(sed -n 4p <<<"$state")"

if [[ "$runner" != runner ]]; then log "no CI runner there, nothing to do"; exit 0; fi
if [[ "$there" != none && "$there" != "$version" &&
      "$(printf '%s\n%s\n' "$version" "$there" | sort -V | tail -1)" == "$there" ]]; then
    log "Xcode $there there is newer than $version here; waits for this Mac's App Store"; exit 0
fi
need_xcode=no; [[ "$there" != "$version" ]] && need_xcode=yes
need_runtime=yes; grep -q "^iOS $sdk " <<<"$state" && need_runtime=no
if [[ "$need_xcode" == no && "$need_runtime" == no && "$ready" == ready ]]; then
    log "in step: Xcode $version, iOS $sdk runtime, runners ready"; exit 0
fi
remote 'sudo -n true' || { log "no passwordless sudo there"; exit 1; }

if [[ "$need_xcode" == yes ]]; then
    if [[ "$job" == job ]]; then log "Xcode $version waits: a job runs there"; exit 0; fi
    log "Xcode $version → there (had $there)"
    remote 'sudo -n rm -rf /Applications/Xcode.app.new && sudo -n mkdir /Applications/Xcode.app.new && sudo -n chown "$(id -un)" /Applications/Xcode.app.new'
    tar -C /Applications -cf - Xcode.app | remote \
        'tar -xf - -C /Applications/Xcode.app.new && codesign --verify /Applications/Xcode.app.new/Xcode.app &&
         sudo -n rm -rf /Applications/Xcode.app && sudo -n mv /Applications/Xcode.app.new/Xcode.app /Applications/Xcode.app &&
         sudo -n rmdir /Applications/Xcode.app.new'
fi

# The runtime that matches the SDK: the disk image MobileAsset downloaded here.
if [[ "$need_runtime" == yes ]]; then
    dmg="$(xcrun simctl runtime list -j | python3 -c "
import json, sys
for r in json.load(sys.stdin).values():
    if r.get('version') == '$sdk' and r.get('state') == 'Ready':
        p = r['path']
        print(p if p.endswith('.dmg') else '')
        break" )"
    if [[ -z "$dmg" ]]; then
        dmg="$(find "$(xcrun simctl runtime list -j | python3 -c "
import json, sys
print(next(r['path'] for r in json.load(sys.stdin).values() if r.get('version') == '$sdk' and r.get('state') == 'Ready'))")" -name '*.dmg' | head -1)"
    fi
    [[ -f "$dmg" ]] || { log "no iOS $sdk runtime image on this Mac yet, later"; exit 0; }
    sum="$(shasum -a 256 "$dmg" | cut -d' ' -f1)"
    log "iOS $sdk runtime → there ($(du -h "$dmg" | cut -f1))"
    remote "cat > /Users/Shared/ios-runtime.dmg" < "$dmg"
    remote "echo '$sum  /Users/Shared/ios-runtime.dmg' | shasum -a 256 -c &&
        sudo -n env DEVELOPER_DIR=$DEVELOPER_DIR xcrun simctl runtime add /Users/Shared/ios-runtime.dmg;
        rm -f /Users/Shared/ios-runtime.dmg"
fi
remote 'sudo -n launchctl kickstart -k system/de.iphoneblog.ci-runner.xcode' &&
    log "de.iphoneblog.ci-runner.xcode runs there (/var/log/ci-runner-xcode.log)"
