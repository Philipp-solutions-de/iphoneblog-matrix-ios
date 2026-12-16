#!/usr/bin/env bash
# What every xcodebuild call of build.sh and perf.sh shares (#406). Sourced:
#
#   xcodebuild_common    the project, build/DerivedData, no plugin or macro prompts, no index
#                        store, and a self-hosted CI Mac's Swift packages (SPM_DIR, build.yml)
#   simulator_signing    arm64 only (the Matrix SDK ships no x86_64 simulator slice), signed ad
#                        hoc, which the simulator accepts
#   pass_to_tests NAME…  exports each set IPHONEBLOG_<NAME> as TEST_RUNNER_IPHONEBLOG_<NAME>:
#                        xcodebuild hands TEST_RUNNER_<NAME> to the test process as <NAME>

xcodebuild_common=(
    -project iphoneblog.xcodeproj
    -derivedDataPath build/DerivedData
    -skipPackagePluginValidation
    -skipMacroValidation
    COMPILER_INDEX_STORE_ENABLE=NO
)
if [[ -n "${SPM_DIR:-}" ]]; then
    xcodebuild_common+=(-clonedSourcePackagesDirPath "$SPM_DIR")
fi
simulator_signing=(ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)

pass_to_tests() { # NAME…
    local name var
    for name in "$@"; do
        var="IPHONEBLOG_$name"
        if [[ -n "${!var:-}" ]]; then export "TEST_RUNNER_$var=${!var}"; fi
    done
}
