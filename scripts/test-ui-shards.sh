#!/usr/bin/env bash
# Tests for ui-shards.py's named tests (build.yml's choice "only"), with made-up sources. Runs in
# the job "Pick a runner" before the choice, and by hand: scripts/test-ui-shards.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/UITests"
cat > "$tmp/UITests/One.swift" <<'S'
final class OneUITests: XCTestCase {
    func testA() throws {
    }
    @MainActor func testB() async throws {
    }
    // func testOld() {
    func testHelper(_ name: String) {
    }
    func tapA() {
    }
}
S
cat > "$tmp/UITests/Two.swift" <<'S'
@MainActor
final class TwoUITests: XCTestCase {
    override func setUp() {
    }
    func testA() {
    }
}
extension OneUITests {
    func testC() {
    }
}
S
cat > "$tmp/built.json" <<'S'
{"values": [{"enabledTests": [{"identifier": "UITests/OneUITests/testA()"},
 {"identifier": "UITests/OneUITests/testB()"}, {"identifier": "UITests/OneUITests/testC()"},
 {"identifier": "UITests/TwoUITests/testA()"}]}]}
S
fails=0
ran() { "$here/ui-shards.py" "$@" 2> "$tmp/err" | tr '\n' ' ' | sed 's/ $//'; }
result() { # want, description, got
    if [[ "$3" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2: want '$1', got '$3'"; fails=$((fails + 1)); fi
}
only() { result "$1" "$2" "$(ran "$tmp/built.json" --only "$3" || true)"; }
names() { result "$1" "$2" "$(ran --check-names "$tmp/UITests" "$3" || true)"; }
refused() { # words of the message, description, names: before the build and after it
    local mode
    for mode in source built; do
        if [[ "$mode" == source ]]; then set -- "$1" "$2" "$3" --check-names "$tmp/UITests" "$3"
        else set -- "$1" "$2" "$3" "$tmp/built.json" --only "$3"; fi
        if "$here/ui-shards.py" "${@:4}" > "$tmp/out" 2> "$tmp/err"; then
            echo "FAIL $2 ($mode): not refused"; fails=$((fails + 1))
        elif [[ -s "$tmp/out" ]] || [[ "$(wc -l < "$tmp/err")" -ne 1 ]] || ! grep -qF -- "$1" "$tmp/err"; then
            echo "FAIL $2 ($mode): $(cat "$tmp/out" "$tmp/err")"; fails=$((fails + 1))
        else
            echo "ok   $2 ($mode)"
        fi
    done
}
only "UITests/OneUITests/testB"  "one test"  "OneUITests/testB"
only "UITests/OneUITests/testA UITests/OneUITests/testB UITests/OneUITests/testC" "a class" "OneUITests"
only "UITests/TwoUITests/testA UITests/OneUITests/testA" "two tests, comma and spaces" " TwoUITests/testA , OneUITests/testA,"
only "UITests/OneUITests/testB UITests/OneUITests/testA UITests/OneUITests/testC" "a test and its class: once each" "OneUITests/testB OneUITests OneUITests"
names "OneUITests/testC TwoUITests" "the sources know the same tests" "OneUITests/testC,TwoUITests"
# The core gate's list on two Macs: each test once, one shard the same as no split, and refusals.
printf '# a comment\n\nOneUITests/testA\nOneUITests/testB\nTwoUITests/testA\n' > "$tmp/list.txt"
# A release after a change to tests only: the named tests in two parts, each test once.
both="$( { ran "$tmp/built.json" --only "OneUITests TwoUITests" 2 1; echo; ran "$tmp/built.json" --only "OneUITests TwoUITests" 2 2; } | tr ' ' '\n' | grep . | sort | tr '\n' ' ')"
result "UITests/OneUITests/testA UITests/OneUITests/testB UITests/OneUITests/testC UITests/TwoUITests/testA " "named tests in two parts: together each once" "$both"
result "2" "the first of two parts is half of them" "$(ran "$tmp/built.json" --only "OneUITests TwoUITests" 2 1 | wc -w | tr -d ' ')"
listed() { ran "$tmp/built.json" --smoke "$tmp/list.txt" "$@" || true; }
all="UITests/OneUITests/testA UITests/OneUITests/testB UITests/TwoUITests/testA"
result "$all" "a list"                     "$(listed)"
result "$all" "a list in one shard"        "$(listed 1 1)"
result "$all" "a list in two shards: each test once" "$( { listed 2 1; echo; listed 2 2; } | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
result "$all" "a list in two shards, the first with other work" "$( { listed 2 1 --preload 50; echo; listed 2 2 --preload 50; } | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
result ""     "no third shard of two"      "$(listed 2 3)"
result ""     "a shard left without a test is refused" "$(listed 4 4)"
refused "no names"                          "empty"                      ""
refused "no names"                          "only separators"            " , ,"
refused "no such UI test: ThreeUITests"     "an unknown class"           "OneUITests ThreeUITests"
refused "no such UI test: OneUITests/testZ" "an unknown test"            "OneUITests/testZ"
refused "no such UI test: testA"            "a test without its class"   "testA"
refused "no such UI test: OneUI"            "a part of a name"           "OneUI"
refused "no such UI test: OneUITests/"      "a slash and no test"        "OneUITests/"
refused "no such UI test: OneUITests/testHelper" "a helper"              "OneUITests/testHelper"
refused "no such UI test: OneUITests/testOld" "a test commented out"     "OneUITests/testOld"
refused "are allowed in the names"          "a shell command"            'OneUITests; echo $(id)'
refused "are allowed in the names"          "a second line"              $'OneUITests\n::error::x'
refused "are allowed in the names"          "letters outside ASCII"      "ÖneUITests"
refused "are allowed in the names"          "an option"                  "--smoke"
(( fails == 0 )) || { echo "$fails failed"; exit 1; }
