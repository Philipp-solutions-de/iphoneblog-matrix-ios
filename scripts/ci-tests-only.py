#!/usr/bin/env python3
"""A release tag after a change to tests only: which UI tests run again, and which earlier run stands
for the rest (ios#638: "the changed tests and their classes run again, not the whole suite").

    ci-tests-only.py     job "Send the shards" of a release run, after the build. Prints
                         `tests=changed`, `names=<classes and tests to run>`, `shards=<list>` and
                         `of=<number>` (parts of about PART_MINUTES each), or nothing: then the full
                         suite runs. The reason, for the run's summary, goes to stderr.

**In doubt everything runs.** The short way needs all of this:
  - The tag's files differ from the earlier run's commit, and only in Swift files of
    Tests/AppTests, UITests, IntegrationTests and PerfTests. The app, scripts, workflows, packages,
    fixtures and every other file mean the full suite; so does no difference at all.
  - The earlier run is a full one (four shards) of build.yml for a release tag or for main, not a
    pull request's, at most MAX_AGE_DAYS old, built with this build's exact Xcode.
  - **Every UI test that does not run again passed there**, in the suite itself, at the first or the
    second try. Not one that was green only alone afterwards, was stopped at its time limit, gave no
    result or is not in the logs. So a run that one test turned red still counts for the others, when
    that test is among the changed ones; that is the case this was made for (v1.2.0-rc5 to rc6).
  - What the changed files give to other tests is readable, and at most MANY further classes use it.

What then runs: every class in a changed file, the classes that use something a changed file declares,
the core paths (core-paths.txt), and tests the earlier run skipped. The unit tests and the sign-in
test always run in full, here as in the full suite. A short run is never the earlier run of another:
most tests are not in its logs.

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, EVENT_NAME, REF, BUILD_XCODE ("27.3 (27C47)"), GH_TOKEN
(actions: read). Test hooks: API_DIR (runs.json, jobs-<run>.json, log-<job>.txt), NOW, HEAD_COMMIT,
CORE_PATHS.
"""
import datetime
import importlib.util
import json
import math
import os
import pathlib
import re
import subprocess
import sys

sys.dont_write_bytecode = True
import testlog  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("ui_shards", HERE / "ui-shards.py")
ui_shards = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_shards)

MANY = 5            # more classes than this behind a changed helper: the full suite
MAX_AGE_DAYS = 7
PART_MINUTES = 40   # unit and sign-in tests included; at most four parts, as the full suite
UNIT_MINUTES = 10
MAX_RUNS = 10       # earlier runs looked at, the newest first
ALLOWED = re.compile(r"Tests/(AppTests|UITests|IntegrationTests|PerfTests)/[\w+/-]+\.swift")
UI = "Tests/UITests/"
SHARD_NAMES = [f"Tests ({n}/4)" for n in range(1, 5)]
SKIPPED = re.compile(r"Test Case '-\[UITests\.(\w+ test\w*)\]' skipped")

WORDS = r"(?:@\w+(?:\([^)]*\))? |(?:public|internal|open|final|indirect|nonisolated|static|class|mutating|override|convenience|required|weak|lazy) )*"
DECLARES = re.compile(WORDS + r"(class|struct|enum|protocol|actor|typealias|func|var|let|extension) +([\w.]+)(.*)")
PRIVATE = re.compile(r"(?:@\w+(?:\([^)]*\))? )*(?:private|fileprivate)\b")
NO_CODE = re.compile(r"$|[ \t})\]]|//|import |@\w+(?:\([^)]*\))?$|#(?:if|else|elseif|endif)\b")


class Unclear(Exception):
    """Why this earlier run, or any, cannot stand for the rest."""


def env(name):
    return os.environ.get(name) or ""


def git(*args):
    return subprocess.run(["git", *args], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout.decode()


def api(path, hook):
    if env("API_DIR"):
        return pathlib.Path(env("API_DIR"), hook).read_text()
    return testlog.gh("api", "--allow-escape-sequences", f"repos/{env('GITHUB_REPOSITORY')}/actions/{path}")


# --- what the changed files mean ---------------------------------------------------------------

def without_comments(text):
    return re.sub(r"(?m)(?:^|(?<=\s))//.*$", "", text)


def exports(path, text, test_classes):
    """The names a file gives to others. A test class counts by its name only: others can only
    inherit from it. Anything this does not understand is Unclear."""
    names, inside = set(), False
    for number, line in enumerate(text.splitlines(), 1):
        if inside and (m := re.match(r"    (?! )(.*)", line)):
            member = m[1]
            if PRIVATE.match(member) or NO_CODE.match(member):
                continue
            d = DECLARES.match(member)
            if not d:
                raise Unclear(f"{path}, line {number}: not clear what it gives to other tests")
            names.add(d[2])
            continue
        if line.startswith("}"):
            inside = False
        if NO_CODE.match(line) or PRIVATE.match(line):
            continue
        d = DECLARES.match(line)
        if not d:
            raise Unclear(f"{path}, line {number}: not clear what it gives to other tests")
        kind, name, rest = d.groups()
        if kind != "extension":
            names.add(name)
        elif name in test_classes:
            names.add(name)
        elif ":" in rest.split("{")[0].split(" where ")[0]:
            raise Unclear(f"{path}, line {number}: an extension that changes what a type is")
        else:
            inside = "}" not in rest
    return names


def classes_to_run(changed, before, after):
    """(classes in the changed files, further classes that use what these files declare)"""
    tests = {p: ui_shards.tests_in(t) for p, t in after.items()}
    classes = {p: {t.split("/")[0] for t in ts} for p, ts in tests.items()}
    every = set().union(*classes.values()) | {t.split("/")[0] for text in before.values() for t in ui_shards.tests_in(text)}
    code = {p: without_comments(t) for p, t in after.items()}
    own, seen, queue = set(), set(changed), list(changed)
    further = set()
    while queue:
        path = queue.pop()
        names = set()
        for version in ((before, after) if path in changed else (after,)):
            if path in version:
                names |= exports(path, version[path], every)
        (own if path in changed else further).update(classes.get(path, ()))
        if not names:
            continue
        uses = re.compile(r"\b(?:" + "|".join(map(re.escape, sorted(names))) + r")\b")
        for other in sorted(set(code) - seen):
            if uses.search(code[other]):
                seen.add(other)
                queue.append(other)
    further -= own
    if len(further) > MANY:
        helpers = ", ".join(pathlib.Path(p).name for p in sorted(changed))
        raise Unclear(f"{len(further)} further test classes use what the changed files declare ({helpers}), more than {MANY}")
    return own, further


def ui_sources(commit):
    paths = [p for p in git("ls-tree", "-r", "--name-only", commit, "--", UI).splitlines() if p.endswith(".swift")]
    return {p: git("show", f"{commit}:{p}") for p in paths}


def changed_files(base, head):
    """The files that differ. Unclear unless all are test code. A moved file counts as two."""
    files = [f for f in git("diff", "--no-renames", "--name-only", "-z", base, head).split("\0") if f]
    if not files:
        raise Unclear("the same files as this tag, nothing changed")
    other = [f for f in files if not ALLOWED.fullmatch(f)]
    if other:
        raise Unclear(f"{len(other)} changed file(s) are not test code, {ascii(other[0])} for one")
    return files


# --- what the earlier run proved ---------------------------------------------------------------

def full_jobs(run):
    """The newest job of each of the four shards, and the build's."""
    jobs = json.loads(api(f"runs/{run['id']}/jobs?per_page=100&filter=all", f"jobs-{run['id']}.json"))
    if jobs["total_count"] > len(jobs["jobs"]):
        raise Unclear("more jobs than GitHub lists at once")
    newest = {}
    # A rerun lists a job that it kept a second time, under a new number: the first one has the log.
    for job in sorted(jobs["jobs"], key=lambda j: -j["run_attempt"]):
        if job["conclusion"] in ("success", "failure") and job["started_at"] >= newest.get(job["name"], job)["started_at"]:
            newest[job["name"]] = job
    for name in SHARD_NAMES:
        steps = {s["name"]: s["conclusion"] for s in newest.get(name, {}).get("steps") or []}
        if steps.get("UI tests") not in ("success", "failure"):
            raise Unclear(f"not a full run: {name} ran no UI tests to their end")
    if newest.get("Build", {}).get("conclusion") != "success":
        raise Unclear("its build was not green")
    return [newest[n] for n in SHARD_NAMES], newest["Build"]


def log(job):
    return api(f"jobs/{job['id']}/logs", f"log-{job['id']}.txt")


def xcode_of(build):
    text = log(build)
    version, number = re.search(r"Z Xcode ([\d.]+)\s", text), re.search(r"Z Build version (\w+)\s", text)
    return f"{version[1]} ({number[1]})" if version and number else ""


def check_rest(shards, rest):
    """Each of these tests passed in the suite; returns those the run skipped."""
    found, skipped = {}, set()
    for shard in shards:
        text = log(shard)
        for name, test in testlog.read(text).items():
            found.setdefault(name.removeprefix("UITests."), []).append(test)
        skipped |= {m.replace(" ", "/") for m in SKIPPED.findall(text)}
    bad, missing = [], []
    for name in sorted(rest):
        if name in found:
            # xcodebuild tries twice; a third result is red-alone.sh's.
            if not all(not t.killed and any(t.tries[:2]) for t in found[name]):
                bad.append(name)
        elif name not in skipped:
            missing.append(name)
    if bad:
        raise Unclear(f"{len(bad)} test(s) that did not change were not green there: {', '.join(bad[:3])}")
    if missing:
        raise Unclear(f"{len(missing)} test(s) have no result there, {missing[0]} for one")
    return (skipped - set(found)) & set(rest)


def core_paths():
    lines = [l.strip() for l in pathlib.Path(env("CORE_PATHS") or HERE / "core-paths.txt").read_text().splitlines()]
    return [l for l in lines if l and not l.startswith("#")]


def parts(tests):
    times = json.loads(ui_shards.TIMES.read_text())
    minutes = UNIT_MINUTES + sum(times.get(t, 60.0) for t in tests) / 60
    return min(4, math.ceil(minutes / PART_MINUTES))


def try_run(run, head):
    base = run["head_sha"]
    if not re.fullmatch(r"[0-9a-f]{40}", base):
        raise Unclear("no commit to compare with")
    shards, build = full_jobs(run)
    try:
        git("cat-file", "-e", base + "^{tree}")
    except subprocess.CalledProcessError:
        git("fetch", "-q", "--no-tags", "--depth=1", "--filter=blob:none", "origin", base)
    files = changed_files(base, head)
    before, after = ui_sources(base), ui_sources(head)
    own, further = classes_to_run({f for f in files if f.startswith(UI)}, before, after)
    everything = {t for text in after.values() for t in ui_shards.tests_in(text)}
    core = core_paths()
    gone = [t for t in core if t not in everything]
    if gone:
        raise Unclear(f"the core path {gone[0]} does not exist any more")
    again = {t for t in everything if t.split("/")[0] in own | further} | set(core)
    there = xcode_of(build)
    if not there or there != env("BUILD_XCODE"):
        raise Unclear(f"built with Xcode {there or 'unknown'}, this tag with {env('BUILD_XCODE') or 'unknown'}")
    skipped = check_rest(shards, everything - again)
    again |= skipped
    names = sorted(own | further) + [t for t in core + sorted(skipped) if t.split("/")[0] not in own | further]
    of_run = f"[run {run['id']}]({run['html_url']}) ({run['head_branch']}, {base[:8]}, {run['created_at'][:10]})"
    lines = [
        "### Only tests changed: a part of the UI tests runs again",
        "",
        f"- **Run here:** {len(again)} of {len(everything)} UI tests, all unit tests and the sign-in test.",
        f"  - Classes in changed files: {', '.join(sorted(own)) or 'none'}",
        f"  - Classes that use something from them: {', '.join(sorted(further)) or 'none'}",
        f"  - The {len(core)} core paths" + (f", and {len(skipped)} test(s) the earlier run skipped" if skipped else ""),
        f"- **Taken from an earlier run:** the other {len(everything - again)} UI tests passed in {of_run}.",
        f"- **Why this is allowed:** between that commit and this one only test code changed ({len(files)} file(s)), "
        f"and both were built with Xcode {there}.",
        "",
        "<details><summary>The changed files</summary>", "", *[f"- `{f}`" for f in files], "", "</details>"]
    return names, parts(again), "\n".join(lines)


def earlier_runs():
    now = datetime.datetime.fromisoformat(env("NOW")) if env("NOW") else datetime.datetime.now(datetime.timezone.utc)
    oldest = (now - datetime.timedelta(days=MAX_AGE_DAYS)).strftime("%Y-%m-%dT%H:%M:%SZ")
    runs, wanted = {}, ("event=push", "event=workflow_dispatch", "event=schedule")
    for query in wanted:
        answer = json.loads(api(f"workflows/build.yml/runs?status=completed&per_page=100&created=>={oldest}&{query}", "runs.json"))
        runs |= {r["id"]: r for r in answer["workflow_runs"]}
    good = []
    for run in runs.values():
        tag = run["event"] == "push" and re.match(r"v\d", run["head_branch"] or "")
        main = run["event"] in ("workflow_dispatch", "schedule") and run["head_branch"] == "main"
        if (tag or main) and str(run["id"]) != env("GITHUB_RUN_ID") and oldest <= run["created_at"] < now.strftime("%Y-%m-%dT%H:%M:%SZ") and \
                (run.get("head_repository") or {}).get("full_name") == env("GITHUB_REPOSITORY"):
            good.append(run)
    return sorted(good, key=lambda r: r["created_at"], reverse=True)[:MAX_RUNS]


def main():
    if env("EVENT_NAME") != "push" or not re.match(r"refs/tags/v\d", env("REF")):
        return print("UI tests: as always, this is no release run", file=sys.stderr)
    reasons = []
    try:
        head = git("rev-parse", (env("HEAD_COMMIT") or "HEAD") + "^{commit}").strip()
        for run in earlier_runs():
            try:
                names, of, summary = try_run(run, head)
            except Exception as error:  # noqa: BLE001 - this run proves nothing; maybe an older one does
                why = str(error) if isinstance(error, Unclear) else f"not readable ({type(error).__name__})"
                reasons.append(f"- [{run['head_branch']}, run {run['id']}]({run['html_url']}): {why}")
                continue
            print(f"tests=changed\nnames={' '.join(names)}\nshards={list(range(1, of + 1))}\nof={of}")
            return print(summary, file=sys.stderr)
    except Exception as error:  # noqa: BLE001 - in doubt everything runs
        reasons.append(f"- no usable answer ({type(error).__name__})")
    print("UI tests: all of them. No earlier run can stand for a part:\n\n" +
          ("\n".join(reasons) or f"- no full run of a tag or of main in the last {MAX_AGE_DAYS} days"), file=sys.stderr)


if __name__ == "__main__":
    main()
