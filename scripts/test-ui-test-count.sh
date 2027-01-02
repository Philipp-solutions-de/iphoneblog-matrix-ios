#!/usr/bin/env bash
# Tests for ui-test-count.sh, in a repository of its own: scripts/test-ui-test-count.sh
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/ui-test-count.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cd "$tmp"; git init -q; mkdir -p Tests/UITests Tests/AppTests
fails=0
tests() { # how many UI tests this commit has
    { echo 'final class AUITests: XCTestCase {'; echo '    func testCaseWillStart(_ testCase: XCTestCase) {}'; echo '    private func testing() {}'
      for ((i = 0; i < $1; i++)); do echo "    func testNumber$i() throws { try walk() }"; done; echo '}'; } > Tests/UITests/A.swift
    echo "func testUnit$1() {}" > Tests/AppTests/B.swift
    git add -A; git -c user.name=t -c user.email=t@example.org commit --allow-empty -qm "$1"
}
want() { # description, exit code, before, now
    tests "$3"; local base code=0; base="$(git rev-parse HEAD)"; tests "$4"
    UI_TEST_LIMIT=5 "$script" "$base" > out 2>&1 || code=$?
    if [[ $code == "$2" ]]; then echo "ok    $1"; else echo "FAIL  $1: exit $code"; cat out; fails=$((fails + 1)); fi
}
tests 3; [[ "$("$script")" == 3 ]] && echo "ok    counts tests, not observers, helpers or unit tests" || { echo "FAIL  counts $("$script"), not 3"; fails=$((fails + 1)); }
want "above the limit, one more is red" 1 7 8
want "above the limit, as many as before is green" 0 7 7
want "above the limit, fewer is green" 0 8 7
want "up to the limit is green" 0 4 5
want "over the limit is red" 1 5 6
want "none left is green" 0 1 0
code=0; "$script" 0000000000000000000000000000000000000000 > out 2>&1 || code=$?
[[ $code == 2 ]] && echo "ok    an unknown base is an error, not green" || { echo "FAIL  unknown base: exit $code"; fails=$((fails + 1)); }
(( fails == 0 )) && echo "all passed" || { echo "$fails failed"; exit 1; }
