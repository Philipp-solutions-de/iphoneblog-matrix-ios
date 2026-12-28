#!/usr/bin/env python3
"""One job at a time on GitHub's hosted Mac image `xcode-27` (docs/mac-runner.md, "GitHub's Mac").

The image takes one job at a time for this repository. A second job is not given a runner and
GitHub cancels it after 15 minutes ("The job was not acquired by Runner of type hosted even
after multiple attempts"): on 2026-12-28 every performance run that started beside another
xcode-27 job ended that way. A release's live upload runs there too. So a job waits here, on
GitHub's free Ubuntu runner, before it queues for the hosted Mac.

    ci-hosted-mac.py perf      perf.yml, before "Performance tests": waits while a release run
                               waits or runs, while another run's job waits for or runs on
                               xcode-27, and while an older performance run waits; at most
                               MAX_WAIT seconds (default 90 minutes). Prints go=true, or go=false
                               after the limit: the measurement is then skipped, with the
                               reason in the job summary, and not red.
    ci-hosted-mac.py release   build.yml, before the live upload: waits while another run's job
                               waits for or runs on xcode-27, at most MAX_WAIT seconds (default
                               150 minutes, a measurement's longest), then goes on either way.

Nothing is cancelled. Any API error, or an answer this script does not understand, means go on.
Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_TOKEN, GITHUB_STEP_SUMMARY (optional).
Test hooks: RUNS_JSON (a file with the runs list), JOBS_DIR (a folder with <run id>.json for each
run's jobs), MAX_WAIT and POLL (seconds).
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


def hosted_jobs(run):
    """The run's jobs that wait for or run on xcode-27."""
    return [j for j in jobs_of(run) if LABEL in (j.get("labels") or []) and j["status"] in ACTIVE]


def still_to_measure(run):
    """An older performance run whose measurement has not ended yet (or not begun)."""
    return not any(j["name"] == "Performance tests" and j["status"] == "completed" for j in jobs_of(run))


def what_blocks(mode):
    """The first thing this job waits for, as text, or "" when the hosted Mac is free for it."""
    runs = active_runs()
    if mode == "perf":
        for r in runs:
            if workflow(r) == "build.yml" and r["event"] == "push" and TAG.match(r["head_branch"] or ""):
                return f"the release run {r['head_branch']} ({r['html_url']}) waits or runs"
    for r in runs:
        for j in hosted_jobs(r):
            return f"\"{j['name']}\" of {workflow(r) or 'a run'} on {r['head_branch']} ({r['html_url']}) is {j['status'].replace('_', ' ')} on {LABEL}"
    if mode == "perf":
        own = int(env("GITHUB_RUN_ID") or 0)
        older = [r for r in runs if workflow(r) == "perf.yml" and r["id"] < own and still_to_measure(r)]
        if older:
            r = min(older, key=lambda r: r["id"])
            return f"the older performance run on {r['head_branch']} ({r['html_url']}) goes first"
    return ""


def main(mode):
    limit = int(env("MAX_WAIT", "5400" if mode == "perf" else "9000"))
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
            line = "GitHub's Mac is free" + (f" after {waited // 60} min of waiting" if said else "")
            print(line, file=sys.stderr)
            if said:
                summary(line + ".")
            print("go=true")
            return 0
        if why != said:
            print(f"waits: {why}", file=sys.stderr)
            said = why
        if waited >= limit:
            if mode == "perf":
                line = (f"Skipped: waited {waited // 60} min for GitHub's Mac ({why}). "
                        "Not measured; this is not a red run.")
                print(line, file=sys.stderr)
                summary(line)
                print("go=false")
            else:
                line = f"Waited {waited // 60} min for GitHub's Mac ({why}); goes on now."
                print(line, file=sys.stderr)
                summary(line)
                print("go=true")
            return 0
        time.sleep(poll)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode not in ("perf", "release"):
        sys.exit("usage: ci-hosted-mac.py perf|release")
    sys.exit(main(mode))
