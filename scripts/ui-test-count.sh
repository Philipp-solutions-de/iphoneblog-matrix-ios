#!/usr/bin/env bash
# At most 250 UI tests (AGENTS.md, "UI tests: at most 250"): a pull request is red when it leaves
# more than the limit and more than it found.
#
#     scripts/ui-test-count.sh            how many this checkout has
#     scripts/ui-test-count.sh <base>     red when they are more than 250 and more than <base> has
#
# While there are more than 250, the number may stay or fall; from 250 down, it may rise to 250.
# Counted is every `func test…()` in Tests/UITests, once, however many devices it runs on. The
# parentheses are part of it: an observer's testCaseWillStart(_:) is no test.
set -euo pipefail
limit="${UI_TEST_LIMIT:-250}"
count() { { git grep -hE 'func test[A-Z0-9][A-Za-z0-9_]*\(\)' ${1:+"$1"} -- Tests/UITests || true; } | wc -l | tr -d ' '; }
now="$(count)"
[[ $# -gt 0 ]] || { echo "$now"; exit 0; }
git rev-parse -q --verify "$1^{commit}" >/dev/null || { echo "ui-test-count.sh: no commit $1 here" >&2; exit 2; }
before="$(count "$1")"
echo "UI tests: $now, before $before, limit $limit"
if (( now > limit && now > before )); then
    echo "::error title=Too many UI tests::$now UI tests, $before before; the limit is $limit. Whoever adds one removes one first (AGENTS.md)."
    exit 1
fi
