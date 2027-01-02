#!/usr/bin/env bash
# The performance tests (docs/performance.md): a throwaway Synapse with a seeded history, the
# blog fixture, the PerfTests scheme in the Perf configuration on an iPhone Pro simulator, and
# the gate that compares the numbers with scripts/perf-baseline.json.
#
#   scripts/perf.sh               build, run, gate
#   scripts/perf.sh run           run and gate without building again; a test that regressed or
#                                 gave no number is measured twice more and judged by the median
#                                 (gate_run). PERF_WARN_ONLY=1, on pull requests: then a warning
#   scripts/perf.sh gate          gate the last result (build/perf.xcresult)
#   scripts/perf.sh baseline      run, then write the medians into scripts/perf-baseline.json
#   PERF_ONLY=testScrollOneChat scripts/perf.sh run     one test (or several, comma-separated)
#   PERF_DEVICE_UDID=<udid> scripts/perf.sh device      build for and run on a real device,
#                                                       signed with APPLE_TEAM_ID (brand.env)
#
# **Its own ports and folders** (8048, 8796, build/perf-synapse), so it runs beside the other
# test servers on a shared Mac. The homeserver is `scripts/homeserver.sh perf`: the test
# server's seed in its own folder and env file.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
# The build at the lowest CPU priority on Thorsten's Mac; the measuring at normal (run, below).
. scripts/low-priority.sh
# A simulator slot before the simulator boots, then the slot's simulator (scripts/session-slot.sh,
# scripts/simulator.sh), and the xcodebuild flags build.sh uses too.
. scripts/session-slot.sh
. scripts/simulator.sh
. scripts/xcodebuild-common.sh
mkdir -p build
action="${1:-all}"
port="${PERF_HOMESERVER_PORT:-8048}"
fixture_port="${PERF_FIXTURE_PORT:-8796}"
# The homeserver behind a phone's round trip (latency-proxy.py), for testOneChatAfterLaunch.
slow_port="${PERF_SLOW_PORT:-8049}"
result=build/perf.xcresult

# **Its own simulator, always the same model** (PERF_MODEL, "iPhone 17 Pro"): a run on another
# model is not comparable with the baselines, so a missing model fails instead of falling back.
# Its keychain is reset before every run, which must never happen to a simulator somebody else
# uses: so it is the session slot's own ("iPhone 17 Pro (slot 2)", as build.sh's; #406), taken
# before the simulator is picked, and two runs at once never share one. Without a slot (CI, a Mac
# without the shared slot directory) it is "perf-iphone-17-pro", on any runtime that has it.
# Made on first use on the newest iOS runtime. PERF_DEVICE (a UDID) overrides it.
model="${PERF_MODEL:-iPhone 17 Pro}"
device="${PERF_DEVICE:-}"
perf_simulator() {
    simulator_take "$(basename "$here") perf.sh" "$model" "$device" "" \
        "perf-507-$(tr '[:upper:] ' '[:lower:]-' <<<"$model")" anywhere
    device="$sim_device"
    [[ -n "$device" ]] || { echo "perf.sh: no $model simulator" >&2; exit 1; }
    echo "perf.sh: $model, simulator $device"
}

# **A real device** (docs/performance.md, "On a device"): signed with the team, no simulator
# flags, and the servers reached over the Mac's LAN address through scripts/lan-forward.py.
if [[ -n "${PERF_DEVICE_UDID:-}" ]]; then
    device="$PERF_DEVICE_UDID"
    team="${APPLE_TEAM_ID:?set APPLE_TEAM_ID, the team that signs for the device}"
    lan="${PERF_LAN_ADDRESS:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1)}"
    # A device not yet in the team is registered on the first build: the team holder's
    # decision, taken once (Thorsten, 2026-11-16, for the iPad Pro).
    signing=(DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates -allowProvisioningDeviceRegistration)
else
    lan=""
    signing=("${simulator_signing[@]}")
fi

common=("${xcodebuild_common[@]}" -scheme PerfTests -configuration Perf "${signing[@]}")
# The build needs no simulator, so it takes no slot: for any simulator, as build.sh's
# build-for-testing, and test-without-building runs it on the slot's (destination, in run).
if [[ -n "${PERF_DEVICE_UDID:-}" ]]; then
    build_destination="id=$PERF_DEVICE_UDID"
else
    build_destination="generic/platform=iOS Simulator"
fi

build() {
    # The build services only: a reniced simulator cannot be raised again, and it is measured
    # at normal priority.
    lower_start
    lowprio xcodebuild "${common[@]}" -destination "$build_destination" build-for-testing 2>&1 | tee build/perf-build.log \
        | grep -E 'error:|\*\* (BUILD|TEST) ' || true
    lower_stop
    grep -q '\*\* TEST BUILD SUCCEEDED \*\*' build/perf-build.log
}

start_servers() {
    # PERF_SEEDED=1: the homeserver on $port was started and seeded beforehand (a seed at live
    # size, PERF_HISTORY, takes longer than a test run; docs/performance.md), so keep it.
    if [[ "${PERF_SEEDED:-}" == 1 && -f build/perf-data.env ]] && curl -sf "http://127.0.0.1:$port/_matrix/client/versions" >/dev/null; then
        set -a; . build/perf-homeserver.env; . build/perf-data.env; set +a
        python3 scripts/blog-fixture-server.py "$fixture_port" "$IPHONEBLOG_TEST_ARTICLE_ROOT" >build/perf-fixture.log 2>&1 &
        echo $! > build/perf-fixture.pid
        python3 scripts/latency-proxy.py "$slow_port" "$port" 50 >build/perf-latency.log 2>&1 &
        echo $! > build/perf-latency.pid
        sleep 1
        return
    fi
    for p in "$port" "$fixture_port"; do
        if lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then
            echo "perf.sh: port $p is taken; set PERF_HOMESERVER_PORT / PERF_FIXTURE_PORT" >&2; exit 1
        fi
    done
    HOMESERVER_PORT="$port" scripts/homeserver.sh perf start
    python3 "${PERF_SEED:-scripts/seed-perf-data.py}"   # NEVER MERGE
    set -a; . build/perf-homeserver.env; . build/perf-data.env; set +a
    python3 scripts/blog-fixture-server.py "$fixture_port" "$IPHONEBLOG_TEST_ARTICLE_ROOT" >build/perf-fixture.log 2>&1 &
    echo $! > build/perf-fixture.pid
    python3 scripts/latency-proxy.py "$slow_port" "$port" 50 >build/perf-latency.log 2>&1 &
    echo $! > build/perf-latency.pid
    sleep 1
    if [[ -n "$lan" ]]; then
        /usr/bin/python3 scripts/lan-forward.py "$lan" "$port" "$fixture_port" >build/perf-forward.log 2>&1 &
        echo $! > build/perf-forward.pid
        sleep 1
    fi
}

stop_servers() {
    [[ -f build/perf-forward.pid ]] && kill "$(cat build/perf-forward.pid)" 2>/dev/null || true
    [[ -f build/perf-fixture.pid ]] && kill "$(cat build/perf-fixture.pid)" 2>/dev/null || true
    [[ -f build/perf-latency.pid ]] && kill "$(cat build/perf-latency.pid)" 2>/dev/null || true
    scripts/homeserver.sh perf stop || true
}

run() {
    trap stop_servers EXIT
    start_servers
    # The phone, or the slot's simulator, taken after the servers as before.
    if [[ -z "$lan" ]]; then perf_simulator; fi
    destination=(-destination "id=$device")
    export TEST_RUNNER_IPHONEBLOG_FIXTURE="http://${lan:-127.0.0.1}:$fixture_port"
    # Where the app writes its frame totals and the tests read them (HitchMetric).
    export TEST_RUNNER_IPHONEBLOG_PERF_STATS="$here/build/perf-stats.json"
    pass_to_tests TEST_HOMESERVER TEST_USER TEST_PASSWORD ONE_ALIAS BLOG_ALIAS CHANNEL_ALIAS PERF_THREAD_SENDER
    [[ -n "$lan" ]] && export TEST_RUNNER_IPHONEBLOG_TEST_HOMESERVER="http://$lan:$port"
    # A device has its own network delay; the proxy is for the simulator.
    [[ -z "$lan" ]] && export TEST_RUNNER_IPHONEBLOG_SLOW_HOMESERVER="http://127.0.0.1:$slow_port"
    if [[ -n "$lan" ]]; then
        # A device keeps its keychain across a reinstall too; testLaunch runs first and signs
        # out, which deletes the stored session before the signed-in tests start.
        unset TEST_RUNNER_IPHONEBLOG_PERF_STATS
    fi
    only=()
    # One test, or several separated by commas (PERF_ONLY=testScrollOneChat,testSwitchTabs).
    local t
    for t in ${PERF_ONLY:+${PERF_ONLY//,/ }}; do only+=(-only-testing "PerfTests/PerformanceTests/$t"); done
    measure build/perf.log "$result" ${only[@]+"${only[@]}"}
}

# **What the Mac was doing during a run** (build/perf-env.log, a line before and after): the hitch
# ratio of testScrollOneChat came in two modes on the same build (docs/performance.md,
# "Self-scrolling"), and none of these explained it; they stay in the log for the next puzzle: other
# booted simulators, Simulator.app, the display (on, locked, its refresh rate), load, swap, Low
# Power Mode and thermal pressure. After the run the app's own frame totals follow, with
# `max_fps`, the simulated screen's maximum (60 or 120).
perf_env() {
    local booted display hz nices=""
    # **The nice values of the measured simulator's processes** (launchd_sim and below, the app
    # among them): build.sh lowers a slot simulator's tree to 20 (low-priority.sh), and a renice
    # cannot be raised again without root, so a simulator a build lowered stays lowered.
    if [[ -n "${device:-}" ]]; then
        local pid
        for pid in $(pgrep -f "launchd_sim.*${device}" 2>/dev/null); do
            nices="$(ps -o nice= -p "$pid" $(lowprio_tree "$pid") 2>/dev/null | sort -n | uniq -c | awk '{printf "%s%sx%s", sep, $1, $2; sep=","}')"
        done
    fi
    booted="$(xcrun simctl list devices booted 2>/dev/null | grep -c '(Booted)' || true)"
    display="$(osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); $.CGDisplayIsAsleep($.CGMainDisplayID()) ? "asleep" : "awake"' 2>/dev/null || echo '?')"
    hz="$(system_profiler SPDisplaysDataType 2>/dev/null | grep -oE '@ [0-9.]+Hz' | tr -d '@ ' | paste -sd, - || true)"
    printf 'perf-env: %s load=%s swap=%s booted=%s simulator_app=%s display=%s locked=%s host_hz=%s lowpower=%s therm=%s sim_nice=%s\n' \
        "$(date +%H:%M:%S)" \
        "$(sysctl -n vm.loadavg | awk '{print $2}')" \
        "$(sysctl -n vm.swapusage | sed -E 's/.*used = ([0-9.]+M).*/\1/')" \
        "$booted" \
        "$(pgrep -qx Simulator && echo yes || echo no)" \
        "$display" \
        "$(ioreg -n Root -d1 | grep -q '"IOConsoleLocked" = Yes' && echo yes || echo no)" \
        "${hz:-?}" \
        "$(pmset -g | awk '/lowpowermode/ {print $2}')" \
        "$(pmset -g therm 2>/dev/null | grep -oE 'CPU_Speed_Limit[^0-9]*[0-9]+' | grep -oE '[0-9]+$' || echo '?')" \
        "${nices:-none}"
}

# **A clean app every run.** The session the last run left in the simulator's keychain names a server
# this run rebuilt, and the app signs in by itself only when nothing is stored. The boot is waited
# for: what follows is lost on a simulator that still starts.
clean_simulator() {
    local bundle_id
    bundle_id="$(scripts/bundle-id.sh)"
    xcrun simctl bootstatus "$device" -b >/dev/null
    xcrun simctl uninstall "$device" "$bundle_id" 2>/dev/null || true
    # Not on a simulator PERF_DEVICE names, which may be somebody's own.
    [[ -z "${PERF_DEVICE:-}" ]] || return 0
    # The keychain outlives the app; without this the app restores a token of the last run's
    # server, is refused with 401, and shows #one-Chat locked.
    xcrun simctl keychain "$device" reset
    keyboard_tip_off "$device"   # the tests type, and the tip would swallow it on an erased simulator
}

measure() {
    local log="$1" bundle="$2"
    shift 2
    if [[ -z "$lan" ]]; then clean_simulator; fi   # never a real phone
    rm -rf "$bundle"
    set +e
    # One retry for a failed test: a loaded CI runner's XCUITest times out reading the screen now
    # and then. perf-gate.py takes the last numbers a test printed, which are the retry's.
    # Measured at normal priority: a background-priority simulator would measure the policy,
    # not the app (scripts/low-priority.sh). Said, so nobody wonders why the Mac is busy.
    lower_stop
    echo "perf.sh: measuring at normal CPU priority" >&2
    local env_log="build/perf-env.log" sampler=""
    if [[ -z "$lan" ]]; then
        echo "perf-env: run $(date '+%F %T') ${PERF_ONLY:-all}" >> "$env_log"
        perf_env >> "$env_log"
        sampler=yes
    fi
    xcodebuild "${common[@]}" "${destination[@]}" -resultBundlePath "$bundle" "$@" \
        test-without-building 2>&1 \
        | tee "$log" | grep -E 'error:|Test Case .*(passed|failed|skipped)|measured \[|\*\* TEST '
    if [[ -n "$sampler" ]]; then
        perf_env >> "$env_log"
        echo "perf-stats: $(cat build/perf-stats.json 2>/dev/null || echo none)" >> "$env_log"
        tail -3 "$env_log" >&2
    fi
    set -e
}

# **A regression is measured three times** (docs/performance.md, "The gate"). On the shared
# runner the Blog's hitch ratio came out between 0 and 70 ms/s for changes that never touched the
# Blog (30 runs up to 2026-12-01), so one run over the line is not yet a regression. The tests the gate found regressed run twice more,
# with the servers still up, and the gate judges each metric by the median of the three bests.
# A test without a number too: on a slow one of GitHub's Macs XCUITest gives up reading the screen,
# twice in a row in 3 of 55 runs up to 2027-01-01, and the next run on main had the number. The gate
# ends with 3 when measuring again can change its verdict, and with 1 when not (a crash, say).
gate_run() {
    local code=0
    python3 scripts/perf-gate.py "$result" || code=$?
    (( code == 3 )) || return $code
    local tests=() t
    while read -r t; do [[ -n "$t" ]] && tests+=(-only-testing "PerfTests/PerformanceTests/$t"); done \
        < build/perf-again.txt
    [[ ${#tests[@]} -gt 0 ]] || return 1
    echo "perf.sh: over the line or no number; measuring $(( ${#tests[@]} / 2 )) test(s) twice more" >&2
    measure build/perf-rerun-1.log build/perf-rerun-1.xcresult "${tests[@]}"
    measure build/perf-rerun-2.log build/perf-rerun-2.xcresult "${tests[@]}"
    python3 scripts/perf-gate.py --median build/perf.log build/perf-rerun-1.log build/perf-rerun-2.log
}

case "$action" in
    all)      build; run; gate_run ;;
    device)   [[ -n "${PERF_DEVICE_UDID:-}" ]] || { echo "perf.sh: set PERF_DEVICE_UDID" >&2; exit 2; }
              build; run ;;
    build)    build ;;
    run)      run; gate_run ;;
    once)     run ;;   # NEVER MERGE: no gate, no second try
    gate)     python3 scripts/perf-gate.py "$result" ;;
    *) echo "usage: scripts/perf.sh [all|build|run|gate|device]" >&2; exit 2 ;;
esac
