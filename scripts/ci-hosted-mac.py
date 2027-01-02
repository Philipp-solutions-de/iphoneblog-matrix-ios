#!/usr/bin/env python3
"""At most two of our jobs at a time on GitHub's hosted Mac image `xcode-27` (docs/mac-runner.md,
"GitHub's Mac"), before a performance run or a run of named tests queues there.

GitHub's capacity for the image varies and is not published: on 2026-12-28 two and four jobs ran
there at once, and one was refused beside two. A job that gets no runner within about 15 minutes
is cancelled ("The job was not acquired by Runner of type hosted even after multiple attempts").
So the performance run, which can wait, waits here on GitHub's free Ubuntu runner:

    ci-hosted-mac.py perf      perf.yml, before "Performance tests": waits while LIMIT (2) other
                               jobs of this repository wait for or run on xcode-27, while a
                               release run waits or runs (it goes first), and while an older
                               performance run has not measured yet; at most MAX_WAIT seconds
                               (default 90 minutes). Prints go=true, or go=false after the limit:
                               the measurement is then skipped, with the reason in the job
                               summary, and not red.
    ci-hosted-mac.py named     build.yml with where = hosted, before its build: the same wait and
                               the same answers, but beside older named runs instead of older
                               performance runs. Such a run counts as one job from its start to
                               its end, also between its build and its tests.

Nothing is cancelled. Any API error, or an answer this script does not understand, means go on.
Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_TOKEN, GITHUB_STEP_SUMMARY (optional).
Test hooks: RUNS_JSON (a file with the runs list), JOBS_DIR (a folder with <run id>.json for each
run's jobs), MAX_WAIT, POLL (seconds) and LIMIT.
"""
import json
import os
import re
import sys
import time
import urllib.request

API = "https://api.github.com"
LABEL = "xcode-27"
TAG = re.compile(r"^v\d")
NAMED = "Named UI tests on GitHub's Mac"   # build.yml's run-name with where = hosted
ACTIVE = ("queued", "in_progress", "waiting", "pending", "requested")


def env(name, default=""):
    return os.environ.get(name, default)


def get(path, hook_file=""):
    if hook_file:
        with open(hook_file) as f:
            return json.load(f)
    req = urllib.request.Request(API + path, headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"),
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)


def summary(line):
    if env("GITHUB_STEP_SUMMARY"):
        with open(env("GITHUB_STEP_SUMMARY"), "a") as f:
            f.write(line + "\n")


def active_runs():
    """The runs of this repository that wait or run, other than this one."""
    repo = env("GITHUB_REPOSITORY")
    runs = get(f"/repos/{repo}/actions/runs?per_page=100", env("RUNS_JSON"))["workflow_runs"]
    return [r for r in runs if r["status"] in ACTIVE and str(r["id"]) != env("GITHUB_RUN_ID")]


def workflow(run):
    return os.path.basename(run.get("path") or "").split("@")[0]


def jobs_of(run):
    repo = env("GITHUB_REPOSITORY")
    hook = os.path.join(env("JOBS_DIR"), f"{run['id']}.json") if env("JOBS_DIR") else ""
    return get(f"/repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100", hook)["jobs"]


def hosted_jobs(run, mode):
    """The run's jobs that wait for or run on xcode-27. A named run between two of its jobs, or an
    older one that has not begun, counts as one."""
    ours = [j for j in jobs_of(run) if LABEL in (j.get("labels") or [])]
    busy = [j for j in ours if j["status"] in ACTIVE]
    if not busy and run.get("display_title") == NAMED and (ours or (mode == "named" and run["id"] < int(env("GITHUB_RUN_ID") or 0))):
        return [{"name": NAMED, "status": "between two jobs" if ours else "about to start"}]
    return busy


def still_to_measure(run):
    """A performance run still in its wait: its measurement has not queued yet (once it has, it
    counts as one of our jobs on xcode-27, or it is over)."""
    return not any(j["name"] == "Performance tests" for j in jobs_of(run))


def what_blocks(mode):
    """The first thing this job waits for, as text, or "" when it may queue for xcode-27."""
    runs = active_runs()
    for r in runs:
        if workflow(r) == "build.yml" and r["event"] == "push" and TAG.match(r["head_branch"] or ""):
            return f"the release run {r['head_branch']} ({r['html_url']}) waits or runs and goes first"
    limit = int(env("LIMIT", "2"))
    busy = [(r, j) for r in runs for j in hosted_jobs(r, mode)]
    if len(busy) >= limit:
        names = "; ".join(f"\"{j['name']}\" of {workflow(r) or 'a run'} on {r['head_branch']} ({j['status'].replace('_', ' ')})"
                          for r, j in busy)
        return f"{len(busy)} of our jobs are on {LABEL} already, the most we send there: {names}"
    if mode != "perf":
        return ""
    own = int(env("GITHUB_RUN_ID") or 0)
    older = [r for r in runs if workflow(r) == "perf.yml" and r["id"] < own and still_to_measure(r)]
    if older:
        r = min(older, key=lambda r: r["id"])
        return f"the older performance run on {r['head_branch']} ({r['html_url']}) goes first"
    return ""


def main(mode):
    limit = int(env("MAX_WAIT", "5400"))
    poll = int(env("POLL", "60"))
    start, said = time.time(), ""
    while True:
        try:
            why = what_blocks(mode)
        except Exception as e:  # in doubt the job goes on
            print(f"no answer from GitHub ({type(e).__name__}): goes on", file=sys.stderr)
            print("go=true")
            return 0
        waited = int(time.time() - start)
        if not why:
            line = "GitHub's Mac has room" + (f" after {waited // 60} min of waiting" if said else "")
            print(line, file=sys.stderr)
            if said:
                summary(line + ".")
            print("go=true")
            return 0
        if why != said:
            print(f"waits: {why}", file=sys.stderr)
            said = why
        if waited >= limit:
            line = (f"Skipped: waited {waited // 60} min for GitHub's Mac ({why}). "
                    "Not measured; this is not a red run." if mode == "perf" else "Nothing was tested.")
            print(line, file=sys.stderr)
            summary(line)
            print("go=false")
            return 0
        time.sleep(poll)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode not in ("perf", "named"):
        sys.exit("usage: ci-hosted-mac.py perf|named")
    sys.exit(main(mode))
