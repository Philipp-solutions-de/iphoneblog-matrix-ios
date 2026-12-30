#!/usr/bin/env bash
# The simulator a local run boots, one block for build.sh, perf.sh and store-screenshots.sh
# (#406). Sourced after scripts/session-slot.sh:
#
#   simulator_take <what> <type> <udid> <name> <fallback> [anywhere]
#       Takes a session slot first (session_slot_take <udid> <what>), then the run's simulator,
#       and sets sim_device (udid, empty when none), sim_name and sim_runtime:
#         <udid> given      that simulator; nothing is picked or made (sim_runtime stays empty)
#         <name> given      the simulator of that name (build.sh's DEVICE_NAME)
#         a slot held       "<type> (slot N)", so two sessions never share one (#431)
#         no slot           <fallback> (CI, a Mac without the shared slot directory)
#       The simulator of that name on the newest iOS runtime, made there of <type> when it has
#       none. With `anywhere` (perf.sh's own simulator outside a slot) one of that name on any
#       runtime will do, and an older runtime is tried when the newest cannot make one.
#   simulator_pick <name> <type> [anywhere]
#       The same choice alone: prints "<runtime> <udid>"; exits non-zero with the reason when
#       there is no iOS runtime or no simulator type of that name.
#
# Never "the first iPhone": the iOS 27.2 runtime's default set holds only the iPhone Duo, a
# foldable whose inner screen gets the iPad layout without a tab bar (docs/mac-runner.md).

simulator_pick() { # name, type, [anywhere]
    xcrun simctl list -j | SIM_NAME="$1" SIM_TYPE="$2" SIM_ANYWHERE="${3:-}" python3 -c '
import json, os, re, subprocess, sys
name, want, anywhere = os.environ["SIM_NAME"], os.environ["SIM_TYPE"], os.environ["SIM_ANYWHERE"] == "anywhere"
data = json.load(sys.stdin)
runtimes = [r for r in data["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable")]
# The general runtime before a device-specific one of the same version (iOS-27-2-iPhone19-4
# runs only the Duo).
runtimes.sort(key=lambda r: (tuple(int(x) for x in r["version"].split(".")),
                             re.search(r"iOS-\d+(-\d+)*$", r["identifier"]) is not None))
# SIM_OS ("26.5", "18"): that iOS version instead of the newest (.github/workflows/older-ios.yml).
wanted = os.environ.get("SIM_OS", "")
if wanted:
    runtimes = [r for r in runtimes if (r["version"] + ".").startswith(wanted + ".")]
if not runtimes:
    sys.exit("simulator.sh: no iOS %sruntime" % (wanted and wanted + " "))
newest_first = [r["identifier"] for r in reversed(runtimes)]
for runtime in newest_first if anywhere else newest_first[:1]:
    for d in data["devices"].get(runtime, []):
        if d["name"] == name and d.get("isAvailable"):
            print(runtime, d["udid"]); sys.exit()
kind = next((t for t in data["devicetypes"] if t["name"] == want), None)
if kind is None:
    sys.exit("simulator.sh: no simulator type %r; types: %s" % (want, [t["name"] for t in data["devicetypes"]][:40]))
errors = []
for runtime in newest_first if anywhere else newest_first[:1]:
    out = subprocess.run(["xcrun", "simctl", "create", name, kind["identifier"], runtime],
                         capture_output=True, text=True)
    if out.returncode == 0:
        print("simulator.sh: created %s (%s) on %s (%s)" % (name, want, runtime, out.stdout.strip()), file=sys.stderr)
        print(runtime, out.stdout.strip()); sys.exit()
    errors.append("%s: %s" % (runtime, out.stderr.strip()[:120]))
sys.exit("simulator.sh: no %s simulator could be made:\n%s" % (want, "\n".join(errors[:8])))
'
}

sim_device="" sim_name="" sim_runtime=""
simulator_take() { # what, type, udid, name, fallback, [anywhere]
    local what="$1" type="$2" anywhere=""
    sim_device="$3" sim_name="$4" sim_runtime=""
    session_slot_take "$sim_device" "$what" || return 1
    [[ -z "$sim_device" ]] || return 0
    if [[ -z "$sim_name" && -n "$SESSION_SLOT_NUMBER" ]]; then
        sim_name="$type (slot $SESSION_SLOT_NUMBER)"
    elif [[ -z "$sim_name" ]]; then
        sim_name="$5" anywhere="${6:-}"
    fi
    read -r sim_runtime sim_device < <(simulator_pick "$sim_name" "$type" "$anywhere") || true
    if [[ -n "$sim_device" ]]; then
        session_slot_device "$sim_device"
        echo "$(basename "$0"): simulator $sim_name ($sim_device)" >&2
    fi
}
