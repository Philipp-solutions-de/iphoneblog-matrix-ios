#!/usr/bin/env bash
# Tests for the core gate: ci-core-gate.py, the two lists, and how build.yml uses them. Runs in the
# job "Pick a runner" before the choice, and by hand: scripts/test-ci-core-gate.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
result() { # want, description, got
    if [[ "$3" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2: want '$1', got '$3'"; fails=$((fails + 1)); fi
}
decide() { # want "gate upload-after" or "stop", description, env…
    local want="$1" what="$2" out; shift 2
    out="$(env -i PATH="$PATH" "$@" "$here/ci-core-gate.py" decide 2>/dev/null)" || out=stop
    result "$want" "$what" "$(sed 's/^[a-z-]*=//' <<<"$out" | tr '\n' ' ' | sed 's/ $//')"
}
tag="EVENT_NAME=push REF=refs/tags/v1.3.0-rc1"
decide "no full"  "a release, no switch: as before, the full suite" $tag WHERE=mac
decide "no full"  "a release, the switch on full"                   $tag WHERE=mac RELEASE_GATE=full
decide "no full"  "a release, a switch nobody knows"                $tag WHERE=mac RELEASE_GATE=Core
decide "yes core" "a release, the switch on core"                   $tag WHERE=mac RELEASE_GATE=core
decide "no full"  "a release, core, none of our Macs"               $tag WHERE=hosted RELEASE_GATE=core
decide "no full"  "a push to main never has a gate"                 EVENT_NAME=push REF=refs/heads/main WHERE=mac RELEASE_GATE=core
decide "no full"  "nor has a pull request"                          EVENT_NAME=pull_request REF=refs/pull/1/merge WHERE=mac RELEASE_GATE=core
decide "no full"  "nor the nightly run"                             EVENT_NAME=workflow_dispatch INPUT_TESTS=full REF=refs/heads/main WHERE=mac RELEASE_GATE=core
decide "no full"  "nor a hand run on a tag"                         EVENT_NAME=workflow_dispatch INPUT_TESTS=full REF=refs/tags/v1.3.0 WHERE=mac RELEASE_GATE=core
decide "yes full" "the core paths by hand on a branch"              EVENT_NAME=workflow_dispatch INPUT_TESTS=core REF=refs/heads/ai/x WHERE=mac
decide "stop"     "not by hand on main (it would upload the beta)"  EVENT_NAME=workflow_dispatch INPUT_TESTS=core REF=refs/heads/main WHERE=mac
decide "stop"     "not by hand on a tag"                            EVENT_NAME=workflow_dispatch INPUT_TESTS=core REF=refs/tags/v1.3.0 WHERE=mac
decide "stop"     "not by hand on GitHub's Mac"                     EVENT_NAME=workflow_dispatch INPUT_TESTS=core REF=refs/heads/ai/x WHERE=hosted

jobs() { # file, "name=status"…
    local file="$1" items="" j; shift
    for j in "$@"; do items="${items:+$items,}{\"name\":\"${j%%=*}\",\"status\":\"${j#*=}\",\"conclusion\":\"x\"}"; done
    printf '{"jobs":[%s]}' "$items" > "$tmp/$file"
}
jobs running.json "Build=completed" "Core paths / Part 1 of 2=completed" "Core paths / Part 2 of 2=in_progress"
jobs ended.json   "Build=completed" "Core paths / Part 1 of 2=completed" "Core paths / Part 2 of 2=completed"
jobs skipped.json "Build=completed" "Core paths=completed"
jobs early.json   "Build=completed" "Send the core paths=completed"
echo '{"message":"Bad credentials"}' > "$tmp/garbage.json"
waits() { # words of the answer, description, file
    local out
    out="$(env -i PATH="$PATH" MAX_WAIT=0 POLL=0 JOBS_JSON="$tmp/$3" "$here/ci-core-gate.py" wait 2>&1)" || out="failed: $out"
    if grep -qF "$1" <<<"$out"; then echo "ok   $2"; else echo "FAIL $2: $out"; fails=$((fails + 1)); fi
}
waits "the core gate ended" "both parts ended: the full suite starts"      ended.json
waits "the core gate ended" "a gate that never ran holds nothing up"       skipped.json
waits "waited 0 min"        "one part still tests: it waits, to the limit" running.json
waits "waited 0 min"        "the gate has no job yet: it waits"            early.json
out="$(env -i PATH="$PATH" MAX_WAIT=60 POLL=0 JOBS_JSON="$tmp/garbage.json" "$here/ci-core-gate.py" wait)"
result "no usable answer from GitHub (KeyError): the full suite starts now" "no usable answer: the full suite starts" "$out"

# The lists: 53 paths, each once, all real tests. Before the build, so a renamed test shows at once.
list() { grep -vE '^[[:space:]]*(#|$)' "$here/$1"; }
result "52 1" "52 paths on an iPhone and one on an iPad" \
    "$(list core-paths.txt | wc -l | tr -d ' ') $(list core-paths-ipad.txt | wc -l | tr -d ' ')"
result "" "no path twice" "$(cat <(list core-paths.txt) <(list core-paths-ipad.txt) | sort | uniq -d)"
if [[ -d "$here/../Tests/UITests" ]]; then
    names="$(cat <(list core-paths.txt) <(list core-paths-ipad.txt) | tr '\n' ' ')"
    if "$here/ui-shards.py" --check-names "$here/../Tests/UITests" "$names" > /dev/null 2> "$tmp/err"; then
        echo "ok   every path is a test that exists"
    else echo "FAIL every path is a test that exists: $(cat "$tmp/err")"; fails=$((fails + 1)); fi
fi

# build.yml: exactly one of the two release jobs can upload, whatever the switch says, and the one
# for the full suite still needs every shard.
python3 - "$here/../.github/workflows" <<'PY' || fails=$((fails + 1))
import pathlib, sys, yaml
folder = pathlib.Path(sys.argv[1])
build = yaml.safe_load((folder / "build.yml").read_text())["jobs"]
gate = yaml.safe_load((folder / "core-gate.yml").read_text())["jobs"]
full, core = build["release"], build["release-after-core"]
fails = []
def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok: fails.append(what)
after = "needs.pick.outputs.upload-after"
check(f"{after} != 'core'" in full["if"] and f"{after} == 'core'" in core["if"]
      and full["if"].replace("!= 'core'", "") == core["if"].replace("== 'core'", ""), "one switch, two release jobs, never both")
check(set(full["needs"]) == {"pick", "build", "test"}, "the upload after the full suite needs every shard")
check(set(core["needs"]) == {"pick", "build", "core-gate"}, "the upload after the core gate needs the gate")
check(all(full[k] == core[k] for k in ("environment", "runs-on", "env", "steps")), "both upload in the same way")
check("always()" not in core["if"] and "cancelled()" not in core["if"] and "failure()" not in core["if"],
      "a red or skipped gate uploads nothing")
check(list(gate) == ["test"], "the gate's job is called test, so the Macs' hook gives it a simulator slot")
check("secrets" not in (folder / "core-gate.yml").read_text() and "secrets" not in build["core-gate"], "the gate sees no secret")
sys.exit(1 if fails else 0)
PY
(( fails == 0 )) && echo "all passed" || { echo "$fails failed"; exit 1; }
