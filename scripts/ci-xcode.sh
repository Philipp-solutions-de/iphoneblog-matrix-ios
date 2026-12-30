#!/usr/bin/env bash
# Prepare Xcode for a CI job, on GitHub's runner or a self-hosted Mac (docs/mac-runner.md, "Xcode").
# GitHub: select the newest Xcode $XCODE_MAJOR.x. A self-hosted Mac: its user has no sudo, its .env sets
# DEVELOPER_DIR; check the version and the iOS runtime, give the job its runner instance's ports
# when the .env names none, and end servers a cancelled job left behind on them.
#
# **A test shard needs exactly the build's Xcode** (#635): it runs products another Mac may have
# built. The job "Build" hands its version on (output `version`, "27.3 (<build number>)"), and a
# job with BUILD_XCODE set stops here when its own differs, before it takes the products.
# Tests: scripts/test-ci-xcode.sh
set -euo pipefail
: "${XCODE_MAJOR:?}"

exact_version() {
    local version
    version="$(xcodebuild -version | awk '/^Xcode / { v = $2 } /^Build version / { b = $3 } END { if (v && b) print v " (" b ")" }')"
    [[ -n "$version" ]] || { echo "::error::xcodebuild -version names no version and build number"; exit 1; }
    [[ -z "${GITHUB_OUTPUT:-}" ]] || echo "version=$version" >> "$GITHUB_OUTPUT"
    if [[ -n "${BUILD_XCODE:-}" && "$BUILD_XCODE" != "$version" ]]; then
        echo "::error title=Another Xcode than the build::${RUNNER_NAME:-This Mac} has Xcode $version, but the products were built with Xcode $BUILD_XCODE. No test ran. Update the older Mac (docs/mac-runner.md, \"Xcode\"), then rerun the failed jobs."
        exit 1
    fi
}

if [[ "${RUNNER_ENVIRONMENT:-}" != self-hosted ]]; then
    xcode="$(ls -d /Applications/Xcode_"${XCODE_MAJOR}"*.app 2>/dev/null | sort -V | tail -1)"
    [[ -n "$xcode" ]] || { ls -d /Applications/Xcode*; exit 1; }
    sudo xcode-select -s "$xcode"
    xcodebuild -version
    exact_version
    exit 0
fi

xcodebuild -version
version="$(xcodebuild -version | sed -n 's/^Xcode //p')"
[[ "${version%%.*}" == "$XCODE_MAJOR" ]] ||
    { echo "::error::$(hostname -s) has Xcode $version, the workflow wants $XCODE_MAJOR.x"; exit 1; }
exact_version
sdk="$(xcodebuild -showsdks | sed -nE 's/.*-sdk iphonesimulator([0-9.]+).*/\1/p' | tail -1)"
xcrun simctl list runtimes | grep "^iOS $sdk " ||
    { echo "::error::No iOS $sdk simulator runtime on $(hostname -s) (docs/mac-runner.md, Xcode)"; exit 1; }

# Thorsten's local test runs on this Mac hold 8008 and 8793; each runner instance has its own
# pair in its .env (setup.sh). A runner set up before that gets the first instance's.
if [[ -z "${TEST_HOMESERVER_PORT:-}" ]]; then
    TEST_HOMESERVER_PORT=18018 FIXTURE_PORT=18019
    { echo "TEST_HOMESERVER_PORT=$TEST_HOMESERVER_PORT"; echo "FIXTURE_PORT=$FIXTURE_PORT"; } >> "$GITHUB_ENV"
fi
for port in "$TEST_HOMESERVER_PORT" "${FIXTURE_PORT:-}"; do
    [[ -n "$port" ]] || continue
    pids="$(lsof -a -ti "tcp:$port" -sTCP:LISTEN -u "$(id -un)" 2>/dev/null || true)"
    [[ -z "$pids" ]] || { echo "ending a leftover server on $port: $pids"; kill $pids; }
done
