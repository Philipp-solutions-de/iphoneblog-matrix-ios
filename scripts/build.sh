#!/usr/bin/env bash
# Build and test for the iOS Simulator, arm64 only and signed ad hoc (scripts/xcodebuild-common.sh).
#
#   scripts/build.sh resolve            fetch the Swift packages only (CI runs it with its own
#                                       time limit: a stalled download fails in minutes)
#   scripts/build.sh build              build the app
#   scripts/build.sh build-for-testing  build the app and every test bundle once, for CI's shards
#   scripts/build.sh test               build and run the unit tests
#   scripts/build.sh ui                 run the UI tests (blog → discussion → swipe back)
#   scripts/build.sh launch-check       install the built app on the job's simulator and launch it
#                                       (CI, before the tests: a broken simulator service fails
#                                       in 2 minutes, not at a step's 30-minute limit)
#   scripts/build.sh integration        run the sign-in test against a test homeserver
#                                       (needs IPHONEBLOG_TEST_* in the environment,
#                                       see scripts/homeserver.sh)
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
# Lowest CPU priority on Thorsten's Mac (scripts/low-priority.sh).
. scripts/low-priority.sh
# The xcodebuild flags build.sh and perf.sh share, and pass_to_tests.
. scripts/xcodebuild-common.sh
mkdir -p build
action="${1:-build}"
# A line with the time, so a CI log shows what each phase of setting up a test run costs.
stamp() { echo "build.sh: $(date +%H:%M:%S) $*" >&2; }

# An iPhone 17 Pro on the newest iOS runtime, created when the machine has none; DEVICE=<udid>
# picks another (the 393 pt screenshots for design pages). DEVICE_NAME gives each Mac runner
# instance its own simulator (its .env sets it).
device_type="${DEVICE_TYPE:-iPhone 17 Pro}"
device="${DEVICE:-}"
runtime=""
device_name="${DEVICE_NAME:-$device_type}"

# **A simulator slot before a simulator boots** (docs/mac-runner.md, "Simulator slots"): on the
# Mac Studio the local sessions share two, and a run that finds none free waits. Given back, and
# the simulator shut down, when this script ends, also on a failure or Ctrl-C. `build`,
# `build-for-testing` and device builds boot none and take none; CI takes its slot in the
# runner's hook.
# **One simulator per session slot** (#431): two sessions on "iPhone 17 Pro" reset its keychain
# and shut it down under each other's running tests. A run in slot 2 uses "iPhone 17 Pro
# (slot 2)", created here the first time. DEVICE or DEVICE_NAME still win; without a slot (CI,
# a Mac without the shared slot directory) the name stays the device type (scripts/simulator.sh).
. scripts/session-slot.sh
. scripts/simulator.sh
case "$action" in
    test|ui|integration|launch-check)
        # Before the slot: giving it back shuts the run's simulator down.
        for named in "${DEVICE:-}" "${DEVICE_NAME:-}"; do
            [[ "${CI:-}" == true || -z "$named" ]] || simulator_not_private "$named" || exit 1
        done
        simulator_take "$(basename "$here") build.sh $action" "$device_type" "$device" "${DEVICE_NAME:-}" "$device_type"
        device="$sim_device" runtime="$sim_runtime"
        [[ -z "$sim_name" ]] || device_name="$sim_name"
        ;;
esac

common=("${xcodebuild_common[@]}" "${simulator_signing[@]}")

# **A red test shows at once** (#638). macOS's grep holds back what it writes into a pipe until
# 4 KB or its end: in CI, where the log is a pipe, a UI shard's 114 result lines all came at
# its last second, 70 minutes late (2026-12-27). --line-buffered passes each line on. In CI each
# red test also becomes an annotation on the run's page, when it fails, not when the step ends.
red_at_once() {
    local line
    while IFS= read -r line; do
        printf '%s\n' "$line"
        if [[ "${GITHUB_ACTIONS:-}" == true && "$line" =~ Test\ Case\ \'-\[([^]]+)\]\'\ failed ]]; then
            echo "::error title=Red test::${BASH_REMATCH[1]} failed (log: build/$1.log)"
        fi
    done
}

run() {
    local name="$1" log="build/$1.log"; shift
    set +e
    lower_start "$device"
    lowprio xcodebuild "$@" 2>&1 | tee "$log" |
        grep --line-buffered -E 'error:|Test Case .*(passed|failed|skipped)|\*\* (BUILD|TEST) |^left behind: ' | red_at_once "$name"
    local status=${PIPESTATUS[0]}
    lower_stop
    # **A test run that ran no test is red** (#638): every -only-testing: filter must have
    # matched a test that ran, and the count goes into the log and the job summary.
    # ALLOW_NO_TESTS=1: a run that is empty on purpose.
    local verb="${*: -1}" filters=() arg
    if [[ "$verb" == test || "$verb" == test-without-building ]]; then
        for arg in "$@"; do [[ "$arg" == -only-testing:* ]] && filters+=("${arg#-only-testing:}"); done
        # The marker tells red-alone.sh, which may turn the job green, that tests never ran.
        rm -f "build/$name.not-run"
        if ! python3 "$here/scripts/tests-ran.py" "$log" ${filters[@]+"${filters[@]}"}; then
            touch "build/$name.not-run"
            (( status != 0 )) || status=1
        fi
    fi
    set -e
    return "$status"
}

# The app's own settings live in its data container (no simctl command reaches them). On a
# booted simulator a failed lookup means the app is not installed, so there is nothing to clear.
clear_app_settings() {
    local data
    local id
    id="$("$here/scripts/bundle-id.sh")"
    data="$(xcrun simctl get_app_container "$device" "$id" data 2>/dev/null)" || return 0
    rm -f "${data:?}/Library/Preferences/$id.plist"
}

# A simulator without the last run's state. A session from an earlier test server survives in
# its keychain, even an uninstall, and its token is dead on a fresh server; and every fresh test
# server has the same @tester, whose "Neue Artikel" rule the app would remember as seeded.
# Both commands fail on a shut-down simulator ("Unable to lookup in current state: Shutdown"),
# which hid the leftovers on machines that keep their simulators (the Mac Studio runner, a
# laptop): boot first, and stop if the reset fails.
# In CI (CI=true) the simulator is a fresh clone of a prepared one instead: the Mac Studio keeps
# its simulators, and their photo library grew by two pictures every run until the photo
# picker's UI query timed out (RichMessagesUITests, 2026-11-21); GitHub's runners start with an
# empty one.
fresh_simulator() {
    stamp "fresh simulator"
    # **One simulator per CI job.** The smoke job runs the unit, sign-in and UI tests in three
    # steps; each cloned and booted its own simulator, about 7 minutes a time on GitHub's runner
    # (2026-12-03). The first step prepares it, the later steps of the same job reuse it and,
    # as on a laptop, only reset the keychain and the app's settings.
    local job_key="${GITHUB_RUN_ID:-}-${GITHUB_RUN_ATTEMPT:-}-${GITHUB_JOB:-}-${SHARD:-}"
    if [[ "${CI:-}" == true && -n "${GITHUB_RUN_ID:-}" && -f build/job-simulator ]] &&
        [[ "$(sed -n 1p build/job-simulator)" == "$job_key" ]] &&
        xcrun simctl list devices booted | grep -q "$(sed -n 2p build/job-simulator)"; then
        device="$(sed -n 2p build/job-simulator)"
        xcrun simctl keychain "$device" reset
        clear_app_settings
        stamp "simulator reused"
        stamp "simulator ready"
        return
    fi
    if [[ "${CI:-}" == true && -n "${runtime:-}" && "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
        clone_golden
        stamp "cloned"
    elif [[ "${CI:-}" == true ]]; then
        # DEVICE named the simulator, or GitHub's runner, a new machine for every job where a
        # golden simulator would be built and then cloned once: erase it, and set it up as the
        # golden one is.
        xcrun simctl shutdown "$device" 2>/dev/null || true
        xcrun simctl erase "$device"
        stamp "erased"
        xcrun simctl bootstatus "$device" -b >/dev/null
        keyboard_tip_off
        for photo in "${test_photos[@]}"; do add_photo "$photo"; done
    else
        stamp "erased"
    fi
    xcrun simctl bootstatus "$device" -b >/dev/null
    stamp "booted"
    if [[ "${CI:-}" != true && "${UPD_KEEP:-}" == 1 ]]; then
        stamp "update test: keychain and settings kept"
    elif [[ "${CI:-}" != true ]]; then
        keyboard_tip_off
        xcrun simctl keychain "$device" reset
        clear_app_settings
    fi
    if [[ "${CI:-}" == true && -n "${GITHUB_RUN_ID:-}" ]]; then
        mkdir -p build && printf '%s\n%s\n' "$job_key" "$device" > build/job-simulator
    fi
    stamp "simulator ready"
}

# **No keyboard tip over the keyboard.** A freshly erased simulator shows "Speed up your typing
# by sliding your finger" with Continue on the first keyboard; it stays until tapped and
# swallows every test's typing (CI 2026-11-29: posting notice, message menu, contacts and
# discussion reply tests, both attempts). Marked as seen, and sliding to type off.
keyboard_tip_off() {
    xcrun simctl spawn "$device" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true
    xcrun simctl spawn "$device" defaults write com.apple.Preferences KeyboardContinuousPathEnabled -bool false
}

# The pictures in the simulator's photo library: an animated GIF, and a photo dated 2001-01-01,
# which the picker labels with "2001".
test_photos=(scripts/fixtures/animation.gif scripts/fixtures/markup-photo.jpg)

# **A golden simulator, cloned for every test step (CI).** Erasing, booting, setting up and
# importing the photos cost 1 to 5 minutes per step, four or five times a run (CI 2026-12-02:
# boot 30 to 90 s after an erase, the photo import once 3 min). The golden simulator does that
# once per machine and runtime: erased, booted, the keyboard tip off, the test photos in its
# library, shut down. Each step deletes its device and clones the golden one under the same name
# (APFS copies on write), so the step starts from the same clean state as after an erase.
# Raise the number in golden_recipe when the recipe changes; a changed fixture photo changes the
# hash. Either way the next step builds the golden simulator anew.
#
# **The golden photo library is shut down settled (recipe 2).** The import can leave the photo
# library with an open file-ingestion transaction that it does not close while the simulator runs
# (still open after 5 minutes, 2026-12-04). Shut down like that, every clone found it on its own
# boot and ran the library's crash recovery: recounts, a cloud feed rebuild (1 s to 200 s on the
# Mac Studio), a second import of every file (on the MacBook Pro, 2 of 3 golden simulators; one
# clone still recovering after 5 minutes). The photo picker most likely shows "Unable to Load
# Photos" when a test opens it during that work (the logs show the recovery, not the picker): on
# the slower MacBook Pro AvatarUITests and RichMessagesUITests, on some shards and not on others,
# clones of one golden simulator passing at 13:04 and failing at 14:23 (v1.0.0-rc2, 2026-12-04).
# So the golden simulator boots again until a boot finds no open transaction
# (photo_library_settled), and its clones start without one.
golden_recipe="2 $(cat "${test_photos[@]}" | shasum | cut -c1-12)"
clone_golden() {
    local golden_name="$device_name (golden)" golden marker work="$device"
    golden="$(device_named "$golden_name")"
    marker="$HOME/Library/Developer/CoreSimulator/Devices/$golden/data/iphoneblog-golden"
    if [[ -z "$golden" || "$(cat "$marker" 2>/dev/null)" != "$golden_recipe" ]]; then
        [[ -n "$golden" ]] && xcrun simctl delete "$golden"
        golden="$(xcrun simctl create "$golden_name" "$device_type" "$runtime")"
        device="$golden"
        xcrun simctl bootstatus "$device" -b >/dev/null
        keyboard_tip_off
        for photo in "${test_photos[@]}"; do add_photo "$photo"; done
        xcrun simctl shutdown "$device"
        stamp "golden simulator: photos imported"
        if photo_library_settled; then
            xcrun simctl shutdown "$device"
            echo "$golden_recipe" > "$HOME/Library/Developer/CoreSimulator/Devices/$golden/data/iphoneblog-golden"
            stamp "golden simulator built"
        else
            # Unmarked, so the next step builds it again; this step's clone may meet the recovery.
            xcrun simctl shutdown "$device" 2>/dev/null || true
            echo "::warning title=Golden simulator::$golden_name: its photo library still recovered an open transaction on the third boot; the next test step builds it again"
        fi
    fi
    xcrun simctl shutdown "$work" 2>/dev/null || true
    xcrun simctl delete "$work"
    device="$(xcrun simctl clone "$golden" "$device_name")"
}

# The device of that name on the runtime build.sh chose, or nothing.
device_named() {
    xcrun simctl list -j devices | RUNTIME="$runtime" NAME="$1" python3 -c '
import json, os, sys
for d in json.load(sys.stdin)["devices"].get(os.environ["RUNTIME"], []):
    if d["name"] == os.environ["NAME"]:
        print(d["udid"]); break'
}

# How a test action reaches its tests: by building the scheme, or, with TEST_WITHOUT_BUILDING=1
# (CI's shards), from the products build-for-testing left in build/DerivedData. Fills the array
# test_args, not a string: an argument with a space stays one word.
#
# **-xctestrun gets -derivedDataPath too.** Without a project xcodebuild makes a new folder
# ~/Library/Developer/Xcode/DerivedData/iphoneblog-<random> for every run and never deletes it:
# 611 folders in one day on the Mac Studio (2026-12-27).
test_args=()
# **Every test has a time limit**: a test that hangs fails there, with its name, and the others
# run on; without one, one hang took a whole shard's 90 minutes (2026-12-28, 15 of 116 run).
# TEST_TIME_LIMIT seconds, rounded up to whole minutes by Xcode: 8 minutes, 15 on GitHub's Mac,
# where green tests took up to 346 s; 0 turns it off. A test at the limit is red, as any.
time_limit=()
test_time_limit="${TEST_TIME_LIMIT:-$([[ "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] && echo 900 || echo 480)}"
if [[ "$test_time_limit" != 0 ]]; then
    time_limit=(-test-timeouts-enabled YES -default-test-execution-time-allowance "$test_time_limit"
        -maximum-test-execution-time-allowance "$test_time_limit")
fi
set_test_args() { # scheme: where the tests come from
    if [[ "${TEST_WITHOUT_BUILDING:-}" == 1 ]]; then
        if [[ -f build/products-incomplete ]]; then
            echo "build.sh: the last build-for-testing failed, so build/DerivedData holds older test products; build again first ($(cat build/products-incomplete))" >&2
            exit 1
        fi
        local xctestrun
        xctestrun="$(ls build/DerivedData/Build/Products/"$1"_*.xctestrun 2>/dev/null | head -1)"
        [[ -n "$xctestrun" ]] || { echo "build.sh: no $1 xctestrun; run build-for-testing first" >&2; exit 1; }
        test_args=(-xctestrun "$xctestrun" -derivedDataPath build/DerivedData -destination "id=$device")
    else
        test_args=("${common[@]}" -scheme "$1" -destination "id=$device")
    fi
}
# The recording of a test run, build/<name>.xcresult: the last run's only. Without the path each run
# leaves another 50 to 90 MB in DerivedData's Logs/Test.
fresh_result() { rm -rf "build/$1.xcresult"; }
test_verb() { if [[ "${TEST_WITHOUT_BUILDING:-}" == 1 ]]; then echo test-without-building; else echo test; fi; }

# A picture in the simulator's photo library, imported until the library shows it. addmedia
# right after a boot, or on a freshly erased simulator, can return before the library is ready
# and the import is lost without a word: the picker then shows no pictures (2026-11-21, CI).
add_photo() {
    local file="$1" library before tries
    library="$HOME/Library/Developer/CoreSimulator/Devices/$device/data/Media/PhotoData/Photos.sqlite"
    photo_count() { sqlite3 -readonly "$library" "SELECT count(*) FROM ZASSET WHERE ZTRASHEDSTATE = 0" 2>/dev/null || echo 0; }
    before="$(photo_count)"
    for tries in 1 2 3; do
        xcrun simctl addmedia "$device" "$file"
        for _ in $(seq 1 30); do
            [[ "$(photo_count)" -gt "$before" ]] && return 0
            sleep 1
        done
        echo "build.sh: $file is not in the photo library after 30 s (import $tries of 3)" >&2
    done
    # No library where CoreSimulator keeps it: nothing to check, the tests will tell.
    [[ -f "$library" ]] || { echo "build.sh: no photo library at $library, import unchecked" >&2; return 0; }
    echo "build.sh: $file never reached the photo library" >&2
    return 1
}

# Boots the shut-down simulator until its photo library starts with no open transaction, letting
# each boot's crash recovery finish first (clone_golden); leaves it booted. The photo daemon
# checks for open transactions several times after the library is available, 14 to 31 s apart on
# the MacBook Pro; with one it logs "handling 1 outstanding transactions..." and runs the
# "CrashRecovery: …" operations, which took up to 66 s after the boot there (2026-12-04). So a
# boot is done when those lines have not changed for 60 s, and the library is settled after a
# boot without one. The files under PhotoData do not show it: the transactions directory is
# empty after every shutdown. Three boots at most, six minutes each.
photo_library_settled() {
    local round since waited log lines last quiet
    for round in 1 2 3; do
        since="$(date '+%Y-%m-%d %H:%M:%S')"
        xcrun simctl boot "$device" 2>/dev/null || true
        xcrun simctl bootstatus "$device" -b >/dev/null
        quiet=0 last=-1
        for waited in $(seq 0 5 360); do
            log="$(xcrun simctl spawn "$device" log show --start "$since" --style compact --predicate \
                'process == "assetsd" AND (composedMessage CONTAINS "Notify library availability" OR composedMessage CONTAINS "Detect and enqueue outstanding" OR composedMessage CONTAINS "outstanding transactions..." OR composedMessage CONTAINS "CrashRecovery")' 2>/dev/null)"
            lines="$(grep -c . <<<"$log" || true)"
            if [[ "$lines" == "$last" ]]; then quiet=$(( quiet + 5 )); else quiet=0; last="$lines"; fi
            [[ "$log" == *"Notify library availability"* ]] && (( quiet >= 60 )) && break
            sleep 5
        done
        if [[ "$log" != *"outstanding transactions..."* && "$log" == *"Notify library availability"* ]]; then
            stamp "photo library settled (boot $round, $waited s)"
            return 0
        fi
        stamp "photo library: boot $round found an open transaction; recovered for $waited s"
        (( round < 3 )) && xcrun simctl shutdown "$device"
    done
    return 1
}

case "$action" in
    resolve)
        # The Matrix SDK's binary (MatrixSDKFFI.xcframework.zip, about 50 MB) once stalled inside
        # xcodebuild's download for over 30 minutes with no CPU and no error, while curl fetched it
        # in seconds (ios#462). On its own step the stall cannot eat the build's time.
        run resolve "${xcodebuild_common[@]}" -scheme iphoneblog -resolvePackageDependencies
        ;;
    build-for-testing)
        # **A failed build leaves a mark** that TEST_WITHOUT_BUILDING refuses (set_test_args): the
        # products of an older build stay in place and would be tested instead, with none of the
        # tests that are new since (two runs of 2026-12-28 tested nothing that way, #638).
        mkdir -p build
        echo "build-for-testing did not finish ($(date '+%F %T'))" > build/products-incomplete
        for scheme in iphoneblog Integration UITests; do
            run "build-for-testing-$scheme" "${common[@]}" -scheme "$scheme" \
                -destination 'generic/platform=iOS Simulator' build-for-testing
        done
        rm -f build/products-incomplete
        # Every debug-only marker must be in this build, or check-release-clean.sh's search for it
        # proves nothing about a Release build (scripts/debug-only-markers.txt).
        app_bundle="$(ls -d build/DerivedData/Build/Products/*-iphonesimulator/iphoneblog.app | head -1)"
        while IFS= read -r marker; do
            [[ -z "$marker" || "$marker" == \#* ]] && continue
            (( ${#marker} >= 16 )) || { echo "build.sh: marker '$marker' is under 16 bytes" >&2; exit 1; }
            grep -r -a -q -- "$marker" "$app_bundle" \
                || { echo "build.sh: the debug-only marker '$marker' is not in $app_bundle" >&2; exit 1; }
        done < scripts/debug-only-markers.txt
        # The upload looks for the same names (check-release-clean.sh), and its checks still find
        # what must not ship.
        scripts/check-direct-messages.sh "$app_bundle"
        scripts/test-upload-check.sh
        # No framework of ours may share a name with iOS's own (the PhotosPicker crash).
        scripts/check-framework-names.sh "$app_bundle"
        ;;
    enumerate-ui)
        # Every UI test the built products hold, for scripts/ui-shards.py, read from the test
        # bundle's Objective-C entry points: a test is an @objc method test…() of an XCTestCase.
        # 0.1 s and no simulator; `xcodebuild -enumerate-tests` booted one for 1 to 2 minutes a
        # shard, which the UI step then erased and booted again (docs/mac-runner.md, "Test shards").
        bundle="$(ls -d build/DerivedData/Build/Products/*-iphonesimulator/UITests-Runner.app/PlugIns/UITests.xctest 2>/dev/null | head -1)"
        [[ -n "$bundle" ]] || { echo "build.sh: no UITests bundle; run build-for-testing first" >&2; exit 1; }
        nm -U "$bundle/UITests" | awk '{print $3}' | grep 'FTo$' | xcrun swift-demangle --simplified \
            | python3 -c '
import json, re, sys
tests = sorted({f"UITests/{m[1]}/{m[2]}()" for line in sys.stdin
                if (m := re.match(r"@objc (?:UITests\.)?(\w+)\.(test\w*)\(\)", line.strip()))})
if not tests:
    sys.exit("build.sh: no UI tests in the bundle")
json.dump({"values": [{"enabledTests": [{"identifier": t} for t in tests]}]}, open("build/ui-tests.json", "w"), indent=1)
print(f"build.sh: {len(tests)} UI tests", file=sys.stderr)
'
        ;;
    build)
        run build "${common[@]}" -scheme iphoneblog -destination 'generic/platform=iOS Simulator' build
        ;;
    test)
        [[ -n "$device" ]] || { echo "build.sh: no iPhone simulator" >&2; exit 1; }
        # In CI the job's one simulator: the unit tests would otherwise boot the runner's old one,
        # which the next step deletes for a clone. Elsewhere the UI tests leave the app signed in, and
        # its session then takes the place of the tests' stand-in for the server
        # (MissingRepliesReadingTests alone, ios#626): keychain and settings go, on this run's own
        # simulator only.
        [[ "${CI:-}" == true ]] || simulator_is_own "$device" || exit 1
        fresh_simulator
        # UNIT_ONLY=AlleRuleTests (or Class/test) runs a part.
        unit_only=()
        [[ -n "${UNIT_ONLY:-}" ]] && unit_only+=(-only-testing:"AppTests/$UNIT_ONLY")
        # UNIT_PART splits them at scripts/unit-not-on-helper.txt: "ours" runs the classes listed
        # there, "helper" all the others. The two together are every unit test, each once.
        case "${UNIT_PART:-}" in
        "") ;;
        ours|helper)
            [[ -z "${UNIT_ONLY:-}" ]] || { echo "build.sh: UNIT_ONLY or UNIT_PART, not both" >&2; exit 1; }
            part_flag=-only-testing; [[ "$UNIT_PART" == ours ]] || part_flag=-skip-testing
            while read -r class; do
                [[ -f "Tests/AppTests/$class.swift" ]] ||
                    { echo "build.sh: scripts/unit-not-on-helper.txt names $class, which is not in Tests/AppTests" >&2; exit 1; }
                unit_only+=("$part_flag:AppTests/$class")
            done < <(grep -vE '^[[:space:]]*(#|$)' scripts/unit-not-on-helper.txt)
            (( ${#unit_only[@]} > 0 )) || { echo "build.sh: scripts/unit-not-on-helper.txt names no class" >&2; exit 1; }
            ;;
        *) echo "build.sh: UNIT_PART is ours or helper" >&2; exit 1 ;;
        esac
        # The checkout the unit tests read sources from (TestSwitchesTests): in CI the bundle may
        # come from another Mac, so #filePath can point at a checkout that is not here.
        export TEST_RUNNER_IPHONEBLOG_SOURCE_ROOT="$here"
        set_test_args iphoneblog
        # RESULT_NAME (red-alone.sh): another log and recording than build/test.*, so the first ones stay.
        result="${RESULT_NAME:-test}"
        fresh_result "$result"
        run "$result" "${test_args[@]}" -resultBundlePath "build/$result.xcresult" ${time_limit[@]+"${time_limit[@]}"} ${unit_only[@]+"${unit_only[@]}"} "$(test_verb)"
        ;;
    launch-check)
        # **A simulator service that cannot launch apps names itself.** On 2026-12-21 one CI Mac's
        # CoreSimulator stopped launching apps: the unit tests' host app hung until the step's
        # 30-minute limit, then "(ipc/mig) server died", with no test started. Here the built app
        # is installed and launched once, 120 s at most. The simulator is the job's one
        # (fresh_simulator), which the test steps after this reuse.
        [[ -n "$device" ]] || { echo "build.sh: no iPhone simulator" >&2; exit 1; }
        fresh_simulator
        app_bundle="$(ls -d build/DerivedData/Build/Products/Debug-iphonesimulator/iphoneblog.app 2>/dev/null | head -1)"
        [[ -n "$app_bundle" ]] || { echo "build.sh: no built iphoneblog.app; run build-for-testing first" >&2; exit 1; }
        bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_bundle/Info.plist")"
        # simctl has no time limit of its own; the hang this catches is simctl waiting forever.
        within() { # seconds, command...
            local limit=$1; shift
            "$@" & local pid=$! waited=0
            while kill -0 "$pid" 2>/dev/null; do
                if (( waited >= limit )); then kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; return 124; fi
                sleep 1; waited=$((waited + 1))
            done
            wait "$pid"
        }
        # The list of booted devices can hang on the same broken service (CI 2026-12-21: the step
        # then ran into its limit after the error): 20 s at most.
        launch_failed() {
            echo "::error title=Simulator cannot launch apps::Simulator service on runner ${RUNNER_NAME:-this Mac} cannot launch apps ($1); restart CoreSimulator" >&2
            within 20 xcrun simctl list devices booted >&2 || echo "build.sh: simctl list devices booted did not answer either" >&2
            exit 1
        }
        stamp "installing $bundle_id"
        within 120 xcrun simctl install "$device" "$app_bundle" || launch_failed "install failed or took over 120 s"
        stamp "launching"
        within 120 xcrun simctl launch "$device" "$bundle_id" || launch_failed "launch failed or took over 120 s"
        xcrun simctl terminate "$device" "$bundle_id" 2>/dev/null || true
        stamp "the app launches"
        ;;
    integration)
        [[ -n "$device" ]] || { echo "build.sh: no iPhone simulator" >&2; exit 1; }
        fresh_simulator
        # xcodebuild hands TEST_RUNNER_<NAME> to the test process as <NAME>.
        export TEST_RUNNER_IPHONEBLOG_TEST_HOMESERVER="${IPHONEBLOG_TEST_HOMESERVER:?}"
        export TEST_RUNNER_IPHONEBLOG_TEST_USER="${IPHONEBLOG_TEST_USER:?}"
        export TEST_RUNNER_IPHONEBLOG_TEST_PASSWORD="${IPHONEBLOG_TEST_PASSWORD:?}"
        # A second account, for a test whose messages come from someone else (ReadElsewherePushTests).
        export TEST_RUNNER_IPHONEBLOG_TEST_USER2="${IPHONEBLOG_TEST_USER2:-}"
        export TEST_RUNNER_IPHONEBLOG_TEST_PASSWORD2="${IPHONEBLOG_TEST_PASSWORD2:-}"
        export TEST_RUNNER_IPHONEBLOG_TEST_ROOMS="${IPHONEBLOG_TEST_ROOMS:-}"
        export TEST_RUNNER_IPHONEBLOG_TEST_MENTION_ROOM="${IPHONEBLOG_TEST_MENTION_ROOM:-}"
        export TEST_RUNNER_IPHONEBLOG_ONE_ALIAS="${IPHONEBLOG_ONE_ALIAS:-}"
        export TEST_RUNNER_IPHONEBLOG_BLOG_ALIAS="${IPHONEBLOG_BLOG_ALIAS:-}"
        export TEST_RUNNER_IPHONEBLOG_CHANNEL_ALIAS="${IPHONEBLOG_CHANNEL_ALIAS:-}"
        set_test_args Integration
        # SIGNIN_ONLY=SignInAndRoomListTests (or Class/test) runs a part (the core gate).
        signin_only=()
        [[ -n "${SIGNIN_ONLY:-}" ]] && signin_only+=(-only-testing:"IntegrationTests/$SIGNIN_ONLY")
        fresh_result integration
        run integration "${test_args[@]}" -resultBundlePath build/integration.xcresult ${time_limit[@]+"${time_limit[@]}"} ${signin_only[@]+"${signin_only[@]}"} "$(test_verb)"
        ;;
    ui)
        # The reader's way from the blog into a discussion and back. Starts the blog fixture;
        # the member test also runs when IPHONEBLOG_TEST_* name a test homeserver.
        [[ -n "$device" ]] || { echo "build.sh: no iPhone simulator" >&2; exit 1; }
        # Booted, too, because addmedia fails without a word on a shut-down simulator. In CI the
        # clone of the golden simulator has the photos already.
        fresh_simulator
        if [[ "${CI:-}" != true ]]; then
            for photo in "${test_photos[@]}"; do add_photo "$photo"; done
        fi
        stamp "photos imported"
        fixture_port="${FIXTURE_PORT:-8793}" # another port beside a running one (docs/mac-runner.md)
        if curl -s -o /dev/null "http://127.0.0.1:$fixture_port/calls"; then
            echo "build.sh: port $fixture_port is taken; stop the old fixture server first" >&2; exit 1
        fi
        python3 scripts/blog-fixture-server.py "$fixture_port" "${IPHONEBLOG_TEST_ARTICLE_ROOT:-\$madebypost}" &
        fixture=$!
        session_slot_exit_hook 'kill "$fixture" 2>/dev/null'
        sleep 1
        export TEST_RUNNER_IPHONEBLOG_FIXTURE="http://127.0.0.1:$fixture_port"
        pass_to_tests TEST_HOMESERVER TEST_USER TEST_PASSWORD TEST_USER2 TEST_PASSWORD2 TEST_USER3 \
            TEST_PASSWORD3 TEST_ADMIN TEST_ADMIN_PASSWORD ONE_ALIAS BLOG_ALIAS CHANNEL_ALIAS \
            TEST_CHANNEL_ROOM TEST_ROOM2 TEST_BLOG_ROOM TEST_CHANNEL_THREAD TEST_ARTICLE_ROOT TEST_SYNAPSE_LOG
        # The browser sign-in has its own small server with an account service (#653): 8 s, so only
        # a run that has the test starts it, not every shard.
        if [[ -n "${IPHONEBLOG_TEST_HOMESERVER:-}" && "${UI_ONLY:-BrowserSignInUITests}" == BrowserSignInUITests* ]] &&
           { [[ -z "${UI_TESTS_FILE:-}" ]] || grep -q '/BrowserSignInUITests/' "$UI_TESTS_FILE"; }; then
            # One hook only: this one takes the place of the fixture server's above.
            session_slot_exit_hook 'kill "$fixture" 2>/dev/null; scripts/homeserver.sh oauth stop'
            # Without it only its own test is red, and the others run.
            if scripts/homeserver.sh oauth start; then
                set -a; . build/oauth-homeserver.env; set +a
                stamp "the browser sign-in's server runs"
            else
                IPHONEBLOG_OAUTH_FAILED=1
                echo "::error title=Browser sign-in::its test server did not start; BrowserSignInUITests fails, the other tests run" >&2
            fi
            pass_to_tests OAUTH_HOMESERVER OAUTH_USER OAUTH_PASSWORD OAUTH_FAILED
        fi
        # RESULT_NAME (red-alone.sh): another log and result bundle than build/ui.*, so the
        # first run's, with its failure screenshots, stays.
        result="${RESULT_NAME:-ui}"
        fresh_result "$result"
        stamp "xcodebuild starts"
        # UI_ONLY=RichMessagesUITests (or Class/test) runs a part; UI_TESTS_FILE names a file with
        # one UITests/Class/test per line (a CI shard, scripts/ui-shards.py).
        only=()
        [[ -n "${UI_ONLY:-}" ]] && only+=(-only-testing:"UITests/$UI_ONLY")
        if [[ -n "${UI_TESTS_FILE:-}" ]]; then
            while read -r t; do [[ -n "$t" ]] && only+=(-only-testing:"$t"); done < "$UI_TESTS_FILE"
            (( ${#only[@]} > 0 )) || { echo "build.sh: $UI_TESTS_FILE is empty" >&2; exit 1; }
        fi
        # A failed test runs once more: on CI's slow runners the simulator now and then fails to
        # launch the app at all ("does not have a process ID"). NO_RETRY=1: once only (the update
        # test, ios#638, whose steps change what the next one finds). UI_REPEAT=10 instead runs each
        # test that many times, the app started anew each time and without the retry: the check that
        # a release-gate test is green every time (#638).
        retry=(-retry-tests-on-failure -test-iterations 2)
        [[ "${NO_RETRY:-}" == 1 ]] && retry=()
        [[ -n "${UI_REPEAT:-}" ]] && retry=(-test-iterations "$UI_REPEAT" -test-repetition-relaunch-enabled YES)
        set_test_args UITests
        run "$result" "${test_args[@]}" -resultBundlePath "build/$result.xcresult" \
            ${time_limit[@]+"${time_limit[@]}"} ${retry[@]+"${retry[@]}"} ${only[@]+"${only[@]}"} "$(test_verb)"
        ;;
    *)
        echo "usage: scripts/build.sh resolve|build|test|launch-check|integration|ui" >&2; exit 2 ;;
esac
