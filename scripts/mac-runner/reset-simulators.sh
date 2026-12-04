#!/usr/bin/env bash
# Give the CI user's runner instances new simulators (docs/mac-runner.md, "Simulators").
# Run as root; setup.sh runs it after every change to the instances, and by hand:
#
#   sudo scripts/mac-runner/reset-simulators.sh <count>
#
# Erasing a simulator, as every test job does (build.sh, fresh_simulator), resets its data but
# not the device's own state outside it. On 2026-12-02 the MacBook Pro went from two instances
# to one; afterwards "iPhone 17 Pro (CI 1)" showed "Unable to Load Photos" in the photo picker
# and hid the links inside the blog web view from XCUITest, on every shard, although each job
# erased it. A deleted and newly created device, under a freshly started CoreSimulatorService,
# had neither fault.
#
# What it does, as the user ci:
#   1. refuses while a job runs (a Runner.Worker of ci), because the job's simulator goes away
#   2. shuts down every simulator of ci and stops ci's CoreSimulatorService
#   3. deletes every device named "… (CI n)" or "… (CI n) (golden)" (build.sh builds the golden
#      one again on the next test step) and every device whose runtime is gone
#   4. creates "iPhone 17 Pro (CI n)" for n = 1 … <count> on the newest iOS runtime, boots each
#      once (the first boot sets up its data, about a minute, which a job would otherwise pay),
#      checks that it came up, and shuts it down again
set -euo pipefail

count="${1:-}"
[[ "$count" =~ ^[1-9]$ ]] || { echo "usage: $0 <instances, 1 to 9>" >&2; exit 1; }
[[ "$(id -u)" == 0 ]] || { echo "Run this as root (sudo)." >&2; exit 1; }
user=ci
device_type="iPhone 17 Pro"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# From /, because the caller may sit in a home ci cannot read.
cd /
sim() { sudo -u "$user" -H env DEVELOPER_DIR="$DEVELOPER_DIR" xcrun simctl "$@"; }

if pgrep -u "$user" -f 'bin/Runner\.Worker' >/dev/null; then
    echo "A job runs as $user; its simulator would go away. Run this again when the Mac is idle" >&2
    echo "(the hold file /Users/Shared/ci-runner-hold stops new jobs on a laptop)." >&2
    exit 2
fi

sim shutdown all 2>/dev/null || true
pkill -u "$user" -f CoreSimulatorService 2>/dev/null || true
for _ in $(seq 1 20); do pgrep -u "$user" -f CoreSimulatorService >/dev/null || break; sleep 1; done

sim list -j devices | python3 -c '
import json, re, sys
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if re.search(r"\(CI \d+\)( \(golden\))?$", d["name"]):
            print(d["udid"], d["name"])
' | while read -r udid name; do
    sim delete "$udid"
    echo "deleted $name ($udid)"
done
sim delete unavailable 2>/dev/null || true

# The newest iOS runtime, the general one before a device-specific one of the same version,
# as build.sh picks it.
runtime="$(sim list -j runtimes | python3 -c '
import json, re, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
rs.sort(key=lambda r: (tuple(int(x) for x in r["version"].split(".")),
                       re.search(r"iOS-\d+(-\d+)*$", r["identifier"]) is not None))
print(rs[-1]["identifier"] if rs else "")
')"
[[ -n "$runtime" ]] || { echo "No iOS runtime yet; build.sh creates the simulators once xcode-upkeep.sh has one." >&2; exit 0; }

for n in $(seq 1 "$count"); do
    name="$device_type (CI $n)"
    udid="$(sim create "$name" "$device_type" "$runtime")"
    sim bootstatus "$udid" -b >/dev/null
    sim shutdown "$udid"
    echo "created $name on $runtime ($udid), booted once"
done
