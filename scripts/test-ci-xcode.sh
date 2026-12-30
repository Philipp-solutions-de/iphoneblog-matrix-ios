#!/usr/bin/env bash
# Tests for ci-xcode.sh's comparison with the build's Xcode, on a stand-in for a self-hosted Mac
# (xcodebuild, xcrun, lsof from files). Runs in build.yml's "Pick a runner", and by hand:
# scripts/test-ci-xcode.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/xcodebuild" <<'FAKE'
#!/usr/bin/env bash
case "$1" in
-version) printf 'Xcode %s\nBuild version %s\n' "$FAKE_XCODE" "$FAKE_BUILD" ;;
-showsdks) printf '\tSimulator - iOS 27.3\t-sdk iphonesimulator27.3\n' ;;
esac
FAKE
printf '#!/usr/bin/env bash\necho "iOS 27.3 (27.3 - 24D1) - com.apple.CoreSimulator.SimRuntime.iOS-27-3"\n' > "$tmp/bin/xcrun"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/lsof"
chmod +x "$tmp/bin/"*
fails=0
check() { # want (ok|stop), description, this Mac's version, its build number, the build's Xcode[, text wanted]
    local got=ok
    : > "$tmp/output"
    env -i PATH="$tmp/bin:$PATH" HOME="$tmp" XCODE_MAJOR=27 RUNNER_ENVIRONMENT=self-hosted RUNNER_NAME=a-mac \
        TEST_HOMESERVER_PORT=1 FIXTURE_PORT=2 GITHUB_OUTPUT="$tmp/output" FAKE_XCODE="$3" FAKE_BUILD="$4" \
        BUILD_XCODE="$5" "$here/ci-xcode.sh" > "$tmp/log" 2>&1 || got=stop
    if [[ "$got" == "$1" ]] && grep -qF -- "${6:-}" "$tmp/log" "$tmp/output"; then echo "ok   $2"
    else echo "FAIL $2: want $1 with \"${6:-}\", got $got"; sed 's/^/     /' "$tmp/log"; fails=$((fails + 1)); fi
}
check ok   "the build job hands its version on"        27.3 24D50 ""              "version=27.3 (24D50)"
check ok   "a shard with the build's Xcode goes on"    27.3 24D50 "27.3 (24D50)"
check stop "another 27.x stops, and says both"         27.2 24C10 "27.3 (24D50)"  "a-mac has Xcode 27.2 (24C10), but the products were built with Xcode 27.3 (24D50)"
check stop "the same version, another build number"    27.3 24D44 "27.3 (24D50)"  "Another Xcode than the build"
check stop "another major version"                     26.4 23E10 ""              "the workflow wants 27.x"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
