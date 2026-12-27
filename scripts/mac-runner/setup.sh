#!/usr/bin/env bash
# Set up the self-hosted GitHub Actions runner on one of the Macs (docs/mac-runner.md).
#
#   scripts/mac-runner/setup.sh                    # the Mac Studio
#   scripts/mac-runner/setup.sh --machine mbp      # the MacBook Pro
#
# --machine is the runner label and the instances' names (<machine>, <machine>-2 …), which
# pick-runner.sh asks for; --count is how many instances, one per job that may run at once
# (instances above it are stopped and unregistered); --slots is how many of their jobs may boot
# a simulator at once (simulator-slot.sh); --priority is `nice` (nice 20 on every core),
# `normal` (no lowering at all) or `background` (nice 20 and the background QoS class:
# efficiency cores only, too slow for a test shard within its 90 minutes, measured 2026-11-27).
# Each Mac's decided values are the defaults, so a run without options never undoes them
# (docs/mac-runner.md, "How many jobs at once" and "Priority"):
#
#   MacBook Pro   --count 2 --slots 1 --priority normal   (Thorsten, 2026-12-01, -03 and -04)
#   Mac Studio    --count 1 --slots 1 --priority normal   (Thorsten, 2026-12-05: "1 runner only")
#
# --helper sets up a team member's Mac (docs/mac-runner.md, "Helper Macs"), started by helper.sh:
# one instance at nice 20, the label `helper` and none of the runner's default labels (so it
# takes no job for [self-hosted, macOS]), a name of its own per Mac, the registration token from
# --token-file instead of gh, and nothing for signing (no Apple intermediates, no Ruby).
#
# Run it as the Mac's admin user, not with sudo: it fetches the registration token with your
# `gh` login, then asks for your password once (sudo) for the rest. Every step checks first, so
# a second run changes nothing and a broken first run can simply be repeated.
#
# What it does:
#   1. creates the hidden standard user `ci` with its own group, no password and no login
#   2. puts `ci` in _developer, so xcodebuild may attach to the simulator without a prompt
#   3. closes every other home folder to other users (chmod go-rwx)
#   4. keeps `ci` off private networks with a pf anchor (iron's WireGuard, the LAN, the NAS)
#   5. a daily root job that keeps Xcode's licence, first launch and iOS runtime in step
#   6. downloads the Actions runner (checksum checked), registers the instances for this one
#      repository with the machine's label, and starts each as a LaunchDaemon under `ci`, with
#      the hooks that let one job at a time on this Mac boot a simulator (simulator-slot.sh);
#      on the Mac Studio the shared slot directory, CI's slot beside the sessions' two
#   7. new simulators for the instances (reset-simulators.sh), none for removed ones
#   8. on a Mac with a battery: the power switch (jobs only on power) and no sleep on power
#   9. on a Mac without one: the runners stop at once while macOS Game Mode is on
#  10. Homebrew's Ruby, for the TestFlight job
set -euo pipefail

repo="Philipp-solutions-de/iphoneblog-matrix-ios"
user="ci"
machine="mac-studio"
runner_count=""
slot_count=""
priority=""
as_root=no
token_file=""
given_token=""
helper=no
while (( $# )); do
    case "$1" in
    --helper) helper=yes; shift ;;
    --token-file) given_token="$2"; shift 2 ;;
    --machine) machine="$2"; shift 2 ;;
    --count) runner_count="$2"; shift 2 ;;
    --slots) slot_count="$2"; shift 2 ;;
    --priority) priority="$2"; shift 2 ;;
    --as-root) as_root=yes; token_file="$2"; shift 2 ;;
    *) echo "usage: $0 [--machine <label>] [--count <n>] [--slots <n>] [--priority nice|normal|background] [--helper --token-file <file>]" >&2; exit 1 ;;
    esac
done
if [[ "$helper" == yes ]]; then
    machine=helper runner_count=1 slot_count=1 priority=nice
fi
# The Mac Studio keeps one instance: with two, its load sat at 500 to 820 with 21 GB of swap and
# Thorsten's own builds were killed (2026-12-04). docs/mac-runner.md "How many jobs at once".
[[ -n "$runner_count" ]] || if [[ "$machine" == mac-studio ]]; then runner_count=1; else runner_count=2; fi
: "${slot_count:=1}" "${priority:=normal}"
[[ "$machine" =~ ^[a-z][a-z0-9-]*$ && "$runner_count" =~ ^[1-9]$ && "$slot_count" =~ ^[1-9]$ &&
    "$priority" =~ ^(background|nice|normal)$ ]] ||
    { echo "--machine wants a lowercase label, --count and --slots 1 to 9, --priority nice, normal or background." >&2; exit 1; }
# What the runner's LaunchDaemon says about priority; everything the runner starts inherits it.
case "$priority" in
background) priority_keys="<key>ProcessType</key><string>Background</string>
  <key>Nice</key><integer>20</integer>
  <key>LowPriorityIO</key><true/>
  <key>LowPriorityBackgroundIO</key><true/>" ;;
nice) priority_keys="<key>ProcessType</key><string>Standard</string>
  <key>Nice</key><integer>20</integer>
  <key>LowPriorityIO</key><true/>
  <key>LowPriorityBackgroundIO</key><true/>" ;;
normal) priority_keys="<key>ProcessType</key><string>Standard</string>" ;;
esac
labels="$machine"
# A helper Mac's name: helper-<six hex digits of its hardware UUID>, the same on every run and
# different on every Mac, without the Mac's own name (the repository is public).
name_base="$machine"
if [[ "$helper" == yes ]]; then
    name_base="helper-$(ioreg -rd1 -c IOPlatformExpertDevice | sed -nE 's/.*"IOPlatformUUID" = "([^"]+)".*/\1/p' | shasum -a 256 | cut -c1-6)"
fi
slot_name()  { if [[ "$1" == 1 ]]; then echo "$name_base"; else echo "$name_base-$1"; fi; }
slot_dir()   { if [[ "$1" == 1 ]]; then echo "/Users/$user/actions-runner"; else echo "/Users/$user/actions-runner-$1"; fi; }
slot_label() { if [[ "$1" == 1 ]]; then echo de.iphoneblog.ci-runner; else echo "de.iphoneblog.ci-runner-$1"; fi; }
runner_version="2.338.2"
runner_sha256="25a065af409ffa317ab4d5a3b614dd15fc9c40f2172bc1b35a1b1258e919a388"
support="/Library/Application Support/ci-runner"
here="$(cd "$(dirname "$0")" && pwd)"

if [[ "$as_root" != yes ]]; then
    [[ "$(id -u)" != 0 ]] || { echo "Run this as yourself, not with sudo." >&2; exit 1; }
    [[ "$(uname -m)" == arm64 ]] || { echo "This is for an Apple-silicon Mac." >&2; exit 1; }
    [[ -d /Applications/Xcode.app ]] || { echo "No /Applications/Xcode.app." >&2; exit 1; }
    # Homebrew's Ruby for the TestFlight job's fastlane (docs/mac-runner.md, "TestFlight"):
    # macOS's Ruby 2.6 is too old for the Bundler in Gemfile.lock. Homebrew as you, not root.
    # Not on a helper Mac: it never uploads.
    if [[ "$helper" == no && -x /opt/homebrew/bin/brew && ! -x /opt/homebrew/opt/ruby/bin/ruby ]]; then
        /opt/homebrew/bin/brew install ruby
    fi
    free_gib=$(( $(df -k /System/Volumes/Data | awk 'NR==2 {print $4}') / 1024 / 1024 ))
    if (( free_gib < 40 )); then
        echo "Only ${free_gib} GiB free on the data volume; the runner needs about 40 (iOS runtime," >&2
        echo "derived data, Swift packages, simulators). Free some space first." >&2
        exit 1
    fi
    token_file="$(mktemp)"
    chmod 600 "$token_file"
    trap 'rm -f "$token_file"' EXIT
    missing=no surplus=no
    for slot in $(seq 1 "$runner_count"); do [[ -f "$(slot_dir "$slot")/.runner" ]] || missing=yes; done
    for slot in $(seq $((runner_count + 1)) 9); do [[ ! -f "/Library/LaunchDaemons/$(slot_label "$slot").plist" ]] || surplus=yes; done
    # Prints nothing: each token goes straight into a file only root and you can read. A helper
    # Mac has no gh with admin rights: helper.sh hands over the one-time code in a file.
    if [[ "$missing" == yes && -n "$given_token" ]]; then
        cat "$given_token" > "$token_file"
        [[ -s "$token_file" ]] || { echo "No registration token in $given_token." >&2; exit 1; }
    elif [[ "$missing" == yes ]]; then
        gh api -X POST "repos/$repo/actions/runners/registration-token" --jq .token > "$token_file"
        [[ -s "$token_file" ]] || { echo "No registration token (gh login with admin on $repo?)." >&2; exit 1; }
    fi
    if [[ "$surplus" == yes ]]; then
        gh api -X POST "repos/$repo/actions/runners/remove-token" --jq .token > "$token_file.remove"
        chmod 600 "$token_file.remove"
        trap 'rm -f "$token_file" "$token_file.remove"' EXIT
    fi
    echo "Now sudo asks for your Mac password."
    if [[ "$helper" == yes ]]; then
        sudo "$0" --as-root "$token_file" --helper
    else
        sudo "$0" --as-root "$token_file" --machine "$machine" --count "$runner_count" --slots "$slot_count" --priority "$priority"
    fi
    exit 0
fi

step() { printf '\n== %s\n' "$*"; }

# 1. The user. dscl rather than sysadminctl, because sysadminctl wants a password and this
# account must have none: nobody signs in as `ci`, launchd starts its one process.
step "user $user"
# A user of that name that this script did not make is someone else's: never take it over on a
# helper Mac. user-created marks ours, and remove.sh deletes only such a user. (Our own Macs'
# users predate the mark; remove.sh knows them by the RealName set below.)
mkdir -p "$support"
if dscl . -read "/Users/$user" UniqueID >/dev/null 2>&1 && [[ "$helper" == yes && ! -f "$support/user-created" ]]; then
    echo "A user $user exists that this script did not create; refusing to take it over." >&2
    exit 1
fi
if ! dscl . -read "/Users/$user" UniqueID >/dev/null 2>&1; then
    id_=600
    while dscl . -search /Users UniqueID "$id_" | grep -q . ||
          dscl . -search /Groups PrimaryGroupID "$id_" | grep -q .; do id_=$((id_ + 1)); done
    dscl . -create "/Groups/$user"
    dscl . -create "/Groups/$user" PrimaryGroupID "$id_"
    dscl . -create "/Groups/$user" RealName "CI runner"
    dscl . -create "/Users/$user"
    touch "$support/user-created"
    dscl . -create "/Users/$user" UniqueID "$id_"
    dscl . -create "/Users/$user" PrimaryGroupID "$id_"
    dscl . -create "/Users/$user" RealName "CI runner"
    dscl . -create "/Users/$user" UserShell /bin/zsh
    dscl . -create "/Users/$user" NFSHomeDirectory "/Users/$user"
    dscl . -create "/Users/$user" Password '*'
    dscl . -create "/Users/$user" IsHidden 1
    echo "created $user with uid and gid $id_"
else
    echo "exists"
fi
uid="$(id -u "$user")"
# A laptop starts its runners only through the power switch (on power, no hold, Xcode ready),
# also right after this script changed them (docs/mac-runner.md, "On a laptop").
start_runner=start
if pmset -g batt | grep -q InternalBattery; then start_runner=nostart; fi
gid="$(id -g "$user")"
if dseditgroup -o checkmember -m "$user" admin >/dev/null 2>&1; then
    echo "$user is an admin; refusing. Remove it from the admin group first." >&2
    exit 1
fi
mkdir -p "/Users/$user"
chown "$user:$gid" "/Users/$user"
chmod 700 "/Users/$user"

# 2. Developer tools without an authorisation prompt (no one is there to answer it).
step "developer tools"
dseditgroup -o checkmember -m "$user" _developer >/dev/null 2>&1 ||
    dseditgroup -o edit -a "$user" -t user _developer
DevToolsSecurity -status | grep -q enabled || DevToolsSecurity -enable

# Apple's WWDR intermediates in the System keychain. The Apple Distribution certificate chains to
# Apple Root CA through one of them; without it codesign cannot build the chain and stops with
# errSecInternalComponent (TestFlight builds 510 and 521 on the MacBook Pro, 2026-12-04). macOS
# ships only the roots, nobody signs in as `ci` for Xcode to add them, and these Macs held only
# the first WWDR certificate, expired in 2023. Pinned by SHA-256; docs/mac-runner.md "Signing".
step "Apple signing intermediates"
[[ "$helper" == no ]] || echo "none on a helper Mac: it signs nothing"
for cert in AppleWWDRCAG3:dcf21878c77f4198e4b4614f03d696d89c66c66008d4244e1b99161aac91601f \
            AppleWWDRCAG4:ea4757885538dd8cb59ff4556f676087d83c85e70902c122e42c0808b5bce14c \
            AppleWWDRCAG5:53fd008278e5a595fe1e908ae9c5e5675f26243264a5a6438c023e3ce2870760 \
            AppleWWDRCAG6:bdd4ed6e74691f0c2bfd01be0296197af1379e0418e2d300efa9c3bef642ca30; do
    [[ "$helper" == no ]] || break
    name="${cert%%:*}" sha="${cert#*:}"
    if security find-certificate -a -Z /Library/Keychains/System.keychain |
        grep -qi "^SHA-256 hash: $sha$"; then
        echo "$name: installed"; continue
    fi
    der="$(mktemp)"
    curl -fsSL -o "$der" "https://www.apple.com/certificateauthority/$name.cer"
    [[ "$(shasum -a 256 "$der" | cut -d' ' -f1)" == "$sha" ]] ||
        { rm -f "$der"; echo "$name: the download does not match its SHA-256" >&2; exit 1; }
    security add-certificates -k /Library/Keychains/System.keychain "$der"
    rm -f "$der"
    echo "$name: added"
done

# 3. Other homes. macOS creates them 755, so any user can read localprojects, worktrees and
# SynologyDrive. Record the old mode once, for docs/mac-runner.md "Removal".
step "home folders closed to other users"
mkdir -p "$support"
for home in /Users/*; do
    name="$(basename "$home")"
    [[ -d "$home" && ! -L "$home" ]] || continue
    case "$name" in Shared|Guest|"$user"|.*) continue ;; esac
    dscl . -read "/Users/$name" UniqueID >/dev/null 2>&1 || continue
    mode="$(stat -f %Lp "$home")"
    grep -q "^$home " "$support/home-modes" 2>/dev/null || echo "$home $mode" >> "$support/home-modes"
    if [[ "$mode" != 700 ]]; then chmod go-rwx "$home"; echo "$home: $mode -> 700"; else echo "$home: 700"; fi
done
# External disks mounted with "ignore ownership" are readable and writable by every user.
mount | sed -nE 's/^.* on (\/Volumes\/.*) \(.*noowners.*$/\1/p' | while read -r mnt; do
    echo "WARNING: $mnt ignores ownership, so $user can read and write it." \
         "Fix: sudo diskutil enableOwnership \"$mnt\""
done

# 4. pf: the runner's user may reach loopback and the internet, nothing private.
step "network wall"
install -m 755 -o root -g wheel "$here/pf-apply.sh" "$support/pf-apply.sh"
sed "s/@UID@/$uid/g" "$here/ci-runner.pf" > "$support/ci-runner.pf"
chown root:wheel "$support/ci-runner.pf"
chmod 644 "$support/ci-runner.pf"
install_daemon() { # label, plist body[, nostart]: nostart leaves starting it to the power switch
    local plist="/Library/LaunchDaemons/$1.plist"
    local tmp; tmp="$(mktemp)"
    printf '%s\n' "$2" > "$tmp"
    plutil -lint "$tmp" >/dev/null
    if ! cmp -s "$tmp" "$plist" 2>/dev/null; then
        launchctl bootout "system/$1" 2>/dev/null || true
        # bootout returns before the service is gone; bootstrapping too soon fails with
        # "5: Input/output error" (2026-11-21, the runner after its priority change).
        for _ in $(seq 1 30); do launchctl print "system/$1" >/dev/null 2>&1 || break; sleep 1; done
        install -m 644 -o root -g wheel "$tmp" "$plist"
        if [[ "${3:-}" == nostart ]]; then
            echo "$1 written; the power switch starts it"
        else
            launchctl bootstrap system "$plist" || { sleep 5; launchctl bootstrap system "$plist"; }
            echo "$1 (re)loaded"
        fi
    else
        [[ "${3:-}" == nostart ]] || launchctl print "system/$1" >/dev/null 2>&1 || launchctl bootstrap system "$plist"
        echo "$1 unchanged"
    fi
    rm -f "$tmp"
}
install_daemon de.iphoneblog.ci-runner.pf "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
  <key>Label</key><string>de.iphoneblog.ci-runner.pf</string>
  <key>ProgramArguments</key><array><string>$support/pf-apply.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>300</integer>
  <key>StandardErrorPath</key><string>/var/log/ci-runner-pf.log</string>
</dict></plist>"
"$support/pf-apply.sh"

# 5. Xcode upkeep: licence, first launch, and the iOS runtime that matches the SDK.
step "Xcode upkeep"
install -m 755 -o root -g wheel "$here/xcode-upkeep.sh" "$support/xcode-upkeep.sh"
install_daemon de.iphoneblog.ci-runner.xcode "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
  <key>Label</key><string>de.iphoneblog.ci-runner.xcode</string>
  <key>ProgramArguments</key><array><string>$support/xcode-upkeep.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>5</integer><key>Minute</key><integer>10</integer></dict>
  <key>WatchPaths</key><array><string>/Applications/Xcode.app/Contents/version.plist</string></array>
  <key>StandardOutPath</key><string>/var/log/ci-runner-xcode.log</string>
  <key>StandardErrorPath</key><string>/var/log/ci-runner-xcode.log</string>
</dict></plist>"

# 6. The runner.
step "runners"
# The power switch and the Studio's Game Mode switch start any instance that is not loaded. While
# a changed LaunchDaemon is booted out, the switch restarted the old one and the new plist then
# failed with "Bootstrap failed: 5: Input/output error" (Studio, 2026-12-04). So they rest while
# the runners change, and come back on any exit, a failed run included.
paused_switches=()
for switch in de.iphoneblog.ci-runner.power de.iphoneblog.ci-runner.studio; do
    if launchctl print "system/$switch" >/dev/null 2>&1; then
        launchctl bootout "system/$switch" 2>/dev/null || true
        paused_switches+=("$switch")
    fi
done
resume_switches() {
    local switch
    for switch in ${paused_switches[@]+"${paused_switches[@]}"}; do
        launchctl print "system/$switch" >/dev/null 2>&1 ||
            launchctl bootstrap system "/Library/LaunchDaemons/$switch.plist" 2>/dev/null || true
    done
}
trap 'resume_switches; rm -f "$token_file" "$token_file.remove"' EXIT
# One booted simulator per Mac, whatever --count says (docs/mac-runner.md, "One simulator at a
# time"): every instance runs the same two hooks, root's files, so no job can change them. A
# path without spaces, because the runner starts a hook by its path.
hooks=/usr/local/libexec/ci-runner
install -d -m 755 -o root -g wheel "$hooks"
install -m 755 -o root -g wheel "$here/simulator-slot.sh" "$hooks/job-started.sh"
install -m 755 -o root -g wheel "$here/simulator-slot.sh" "$hooks/job-completed.sh"
# A helper Mac's own command for status, pause, resume and removal (helper.sh), with the removal
# beside it, and the Xcode version our Macs build with, which xcode-upkeep.sh then holds it to.
if [[ "$helper" == yes ]]; then
    install -m 755 -o root -g wheel "$here/remove.sh" "$hooks/remove.sh"
    install -d -m 755 -o root -g wheel /usr/local/bin
    install -m 755 -o root -g wheel "$here/helper.sh" /usr/local/bin/ci-helfer
    printf '%s\n' "$(sed -n 's/^xcode_version="\(.*\)"$/\1/p' "$here/helper.sh")" > "$support/xcode-version"
fi
# The Mac Studio's simulators are shared with the owner's Claude sessions: 3 slots in all, slot 1
# for CI and 2 and 3 for the sessions' build.sh (the owner, 2026-12-07). With the shared
# directory the hooks take slot 1 and ignore --slots; without it (the MacBook Pro) they keep
# their own --slots under ~ci.
if [[ "$machine" == mac-studio ]]; then
    "$here/simulator-slot.sh" init "ci 1" "session 2 3"
fi
# From /, because the caller sits in a home ci may not read (getcwd warnings otherwise).
as_ci() { (cd / && sudo -u "$user" -H "$@"); }
as_ci mkdir -p "/Users/$user/Library/Logs"
tarball="/Users/$user/actions-runner-$runner_version.tar.gz"
restart=()
for slot in $(seq 1 "$runner_count"); do
    dir="$(slot_dir "$slot")"
    name="$(slot_name "$slot")"
    label="$(slot_label "$slot")"
    if [[ ! -x "$dir/config.sh" ]]; then
        # Checked every time: a download cut short by an aborted run stays behind, and tar
        # failed on it ("truncated gzip input", 2026-12-03).
        if ! echo "$runner_sha256  $tarball" | shasum -a 256 -c - >/dev/null 2>&1; then
            rm -f "$tarball"
            as_ci curl -fsSL -o "$tarball" \
                "https://github.com/actions/runner/releases/download/v$runner_version/actions-runner-osx-arm64-$runner_version.tar.gz"
            echo "$runner_sha256  $tarball" | shasum -a 256 -c -
        fi
        as_ci mkdir -p "$dir"
        as_ci tar -xzf "$tarball" -C "$dir"
    fi
    if [[ ! -f "$dir/.runner" ]]; then
        [[ -s "$token_file" ]] || { echo "No registration token." >&2; exit 1; }
        token="$(cat "$token_file")"
        # A helper Mac carries only its own label: with the defaults (self-hosted, macOS, ARM64)
        # it would take every job sent to [self-hosted, macOS] at once.
        default_labels=()
        [[ "$helper" == no ]] || default_labels=(--no-default-labels)
        (cd "$dir" && sudo -u "$user" -H ./config.sh --unattended --replace \
            --url "https://github.com/$repo" --token "$token" \
            --name "$name" --labels "$labels" ${default_labels[@]+"${default_labels[@]}"} --work _work)
        unset token
    else
        echo "$name: registered"
    fi
    # What a job finds: the system tools, Xcode's python3 and git, ~/.local/bin for uv. After
    # config.sh, which writes the caller's PATH into .path (it held Thorsten's own folders).
    # Each instance has its own ports and simulator, so four jobs side by side never meet, and
    # none meets Thorsten's own test runs on 8008 and 8793.
    as_ci sh -c "printf '%s\n' '/Users/$user/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin' > '$dir/.path'"
    as_ci sh -c "printf '%s\n' 'LANG=en_US.UTF-8' 'DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer' \
        'TEST_HOMESERVER_PORT=180${slot}8' 'FIXTURE_PORT=180${slot}9' 'DEVICE_NAME=iPhone 17 Pro (CI $slot)' \
        'MAC_PRIORITY=$priority' 'SIMULATOR_SLOTS=$slot_count' \
        'ACTIONS_RUNNER_HOOK_JOB_STARTED=$hooks/job-started.sh' \
        'ACTIONS_RUNNER_HOOK_JOB_COMPLETED=$hooks/job-completed.sh' > '$dir/.env.new' &&
        if cmp -s '$dir/.env.new' '$dir/.env'; then rm '$dir/.env.new'; else mv '$dir/.env.new' '$dir/.env'; fi"
    # The runner reads .env when it starts: an instance whose listener is older than its .env
    # restarts once the other instances are set up (below). The file is only rewritten when its
    # contents change.
    listener="$(pgrep -f "$dir/bin/Runner.Listener" | head -1 || true)"
    if [[ -n "$listener" ]] &&
        (( $(date -j -f "%a %b %d %T %Y" "$(ps -o lstart= -p "$listener")" +%s 2>/dev/null) < $(stat -f %m "$dir/.env") )); then
        restart+=("$slot")
    fi
    install_daemon "$label" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
  <key>Label</key><string>$label</string>
  <key>UserName</key><string>$user</string>
  <key>GroupName</key><string>$user</string>
  <key>InitGroups</key><true/>
  <key>SessionCreate</key><true/>
  <key>ProgramArguments</key><array><string>$dir/bin/runsvc.sh</string></array>
  <key>WorkingDirectory</key><string>$dir</string>
  <key>EnvironmentVariables</key><dict>
    <key>HOME</key><string>/Users/$user</string>
    <key>USER</key><string>$user</string>
    <key>LANG</key><string>en_US.UTF-8</string>
    <key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>ACTIONS_RUNNER_SVC</key><string>1</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <!-- Priority, inherited by every process the runner starts (xcodebuild, simctl, the test
       homeserver): --priority, docs/mac-runner.md "Priority". lower-priority.sh covers what
       launchd starts outside this tree. -->
  $priority_keys
  <key>StandardOutPath</key><string>/Users/$user/Library/Logs/$label.log</string>
  <key>StandardErrorPath</key><string>/Users/$user/Library/Logs/$label.log</string>
</dict></plist>" "$start_runner"
done
rm -f "$tarball"
# Restart only between jobs: restarting an instance kills the job it runs. A busy instance takes
# its next job within seconds of the last, so look every second, not every ten.
for slot in ${restart[@]+"${restart[@]}"}; do
    dir="$(slot_dir "$slot")"; name="$(slot_name "$slot")"; label="$(slot_label "$slot")"
    waited=0
    while pgrep -f "$dir/bin/Runner.Worker" >/dev/null; do
        (( waited % 300 == 0 )) && echo "$name: .env changed; waiting for its job to end (${waited} s)"
        sleep 1; waited=$(( waited + 1 ))
    done
    launchctl kickstart -k "system/$label" && echo "$name: restarted for its new .env after ${waited} s"
done

# Instances above --count: stop, unregister, delete (their work folders go too).
for slot in $(seq $((runner_count + 1)) 9); do
    label="$(slot_label "$slot")"
    plist="/Library/LaunchDaemons/$label.plist"
    [[ -f "$plist" ]] || continue
    launchctl bootout "system/$label" 2>/dev/null || true
    for _ in $(seq 1 30); do launchctl print "system/$label" >/dev/null 2>&1 || break; sleep 1; done
    dir="$(slot_dir "$slot")"
    if [[ -f "$dir/.runner" && -s "$token_file.remove" ]]; then
        (cd "$dir" && sudo -u "$user" -H ./config.sh remove --token "$(cat "$token_file.remove")") || true
    fi
    rm -f "$plist"
    rm -rf "$dir"
    echo "$(slot_name "$slot") removed"
done

# New simulators for the instances, and none for the removed ones. An erase per job does not
# reset a device's state outside its data (docs/mac-runner.md, "Simulators").
step "simulators"
if ! "$here/reset-simulators.sh" "$runner_count"; then
    echo "WARNING: simulators not renewed; run sudo $here/reset-simulators.sh $runner_count when no job runs"
fi

# 8. A laptop: jobs only on power, and on power it does not sleep (docs/mac-runner.md,
# "On a laptop"). caffeinate -s holds off system sleep only while on power; the display may
# still sleep, and a closed lid without an external display still sleeps.
if pmset -g batt | grep -q InternalBattery; then
    step "power switch"
    install -m 755 -o root -g wheel "$here/power-switch.sh" "$support/power-switch.sh"
    install_daemon de.iphoneblog.ci-runner.power "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
  <key>Label</key><string>de.iphoneblog.ci-runner.power</string>
  <key>ProgramArguments</key><array><string>$support/power-switch.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>30</integer>
  <key>StandardOutPath</key><string>/var/log/ci-runner-power.log</string>
  <key>StandardErrorPath</key><string>/var/log/ci-runner-power.log</string>
</dict></plist>"
    install_daemon de.iphoneblog.ci-runner.awake "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
  <key>Label</key><string>de.iphoneblog.ci-runner.awake</string>
  <key>ProgramArguments</key><array><string>/usr/bin/caffeinate</string><string>-s</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict></plist>"
else
    # 9. A desktop (the Mac Studio): its runners stop at once while macOS Game Mode is on
    # (docs/mac-runner.md, "The Mac Studio and Game Mode"). Game Mode must follow its automatic
    # policy, or it reads "on" all the time.
    step "Game Mode"
    gpc=/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl
    if "$gpc" game-mode status 2>/dev/null | grep -q 'forced always on'; then
        echo "WARNING: Game Mode is forced on, so the runners would never run. Fix, as yourself:" \
             "$gpc game-mode set auto"
    fi
    # Its predecessor, which knew only Game Mode.
    if [[ -f /Library/LaunchDaemons/de.iphoneblog.ci-runner.game.plist ]]; then
        launchctl bootout system/de.iphoneblog.ci-runner.game 2>/dev/null || true
        rm -f /Library/LaunchDaemons/de.iphoneblog.ci-runner.game.plist "$support/game-pause.sh" /var/log/ci-runner-game.log
        echo "de.iphoneblog.ci-runner.game removed"
    fi
    # The switch's earlier version paused ci's processes with SIGSTOP instead of stopping them.
    if [[ -f "$support/game-paused" ]]; then
        pkill -CONT -u ci 2>/dev/null || true
        rm -f "$support/game-paused"
    fi
    switch_changed=no
    cmp -s "$here/studio-switch.sh" "$support/studio-switch.sh" || switch_changed=yes
    install -m 755 -o root -g wheel "$here/studio-switch.sh" "$support/studio-switch.sh"
    install_daemon de.iphoneblog.ci-runner.studio "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
  <key>Label</key><string>de.iphoneblog.ci-runner.studio</string>
  <key>ProgramArguments</key><array><string>$support/studio-switch.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/ci-runner-studio.log</string>
  <key>StandardErrorPath</key><string>/var/log/ci-runner-studio.log</string>
</dict></plist>"
    if [[ "$switch_changed" == yes ]]; then # a new script with the same plist: restart it
        launchctl kickstart -k system/de.iphoneblog.ci-runner.studio
        echo "de.iphoneblog.ci-runner.studio restarted"
    fi
fi
# xcode-upkeep.sh starts the runners once Xcode is ready (on a laptop through the power
# switch); until then GitHub sees them offline.
sdk="$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -showsdks 2>/dev/null |
    sed -nE 's/.*-sdk iphonesimulator([0-9.]+).*/\1/p' | tail -1)"
if ! xcrun simctl list runtimes 2>/dev/null | grep -q "^iOS $sdk "; then
    for slot in $(seq 1 "$runner_count"); do launchctl bootout "system/$(slot_label "$slot")" 2>/dev/null || true; done
    echo "runners wait for the iOS $sdk runtime; de.iphoneblog.ci-runner.xcode starts them (/var/log/ci-runner-xcode.log)"
fi

step "done"
echo "$runner_count runners run as $user. Check: gh api repos/$repo/actions/runners --jq '.runners[] | {name,status,busy}'"
