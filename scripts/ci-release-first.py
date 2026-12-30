#!/usr/bin/env python3
"""Who goes first on the Macs: a release run, main, pull requests, then the late runs
(docs/mac-runner.md, "Who goes first").

A release run is a run of build.yml for a tag v… (a release candidate). GitHub hands a free Mac
instance to whichever job waits, with no rank, so a release run stood behind every run queued
before it: in rc6 its first shard waited 65 minutes. The runners and labels stay as they are;
instead other runs hold back before they queue for a Mac.

    ci-release-first.py wait     jobs "Pick a runner" and "Send the shards" of build.yml: while
                                 a run that ranks before this one waits or runs and its test jobs
                                 are not all on a Mac yet, this run waits here, on GitHub's free
                                 Ubuntu runner, at most MAX_WAIT seconds in all (default 60
                                 minutes, less WAITED), then goes on
    ci-release-first.py nightly  nightly.yml and ipad-nightly.yml: prints release=busy while a
                                 release run waits or runs; the night then skips, and its page
                                 says why

Never held back: a release run itself, a pull request from a fork (it runs on GitHub's Macs and
never reaches ours) and events other than push, pull_request and workflow_dispatch. Nothing is cancelled. Any API error, or an answer this
script does not understand, counts as no release run: the run goes on at once.

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_TOKEN, GITHUB_EVENT_NAME, GITHUB_REF,
HEAD_REPO (for a pull request, the head repository), GITHUB_STEP_SUMMARY (optional).
Test hooks: RUNS_JSON (a file with the runs list), JOBS_DIR (a folder with <run id>.json for
each run's jobs), MAX_WAIT and POLL (seconds). Prints `release=busy|free` for $GITHUB_OUTPUT
and the reason on stderr.
"""
import json
import os
import re
import sys
import time
import urllib.request

API = "https://api.github.com"
TAG = re.compile(r"^v\d")
SHARD = re.compile(r"^Tests \(\d+/\d+\)$")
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


# **Who goes first on the Macs** (#666): a release run, then main, then pull requests and hand
# runs on branches, then the nightly run, hand runs on main and the SDK update. A run waits only
# for runs of a higher rank, so the first never waits. The weekly run and forks' pull requests
# run on GitHub's Macs and neither wait nor hold anyone.
RELEASE, MAIN, BRANCH, LATE = 0, 1, 2, 3
NAMES = {RELEASE: "a release run", MAIN: "main", BRANCH: "a pull request", LATE: "a late run"}


def rank_of_run(run):
    """The rank of another run of build.yml, from the runs API; None if it never needs our Macs."""
    event, branch = run.get("event"), run.get("head_branch") or ""
    if event == "push" and TAG.match(branch):
        return RELEASE
    if event == "push" and branch == "main":
        return MAIN
    if event == "pull_request":
        head = (run.get("head_repository") or {}).get("full_name")
        return BRANCH if head == env("GITHUB_REPOSITORY") else None
    if event == "push":
        return BRANCH
    if event == "workflow_dispatch":
        if run.get("display_title") == "Named UI tests on GitHub's Mac":   # build.yml's run-name
            return None
        # The API does not show the inputs: a hand run on main is the nightly run as a rule.
        return LATE if branch in ("main", "sdk-bump") else BRANCH
    return None


def own_rank():
    """This run's rank, from its own event; None if it never waits."""
    event, ref = env("GITHUB_EVENT_NAME"), env("GITHUB_REF")
    if event == "push" and ref.startswith("refs/tags/"):
        return RELEASE
    if event == "push" and ref == "refs/heads/main":
        return MAIN
    if event == "workflow_dispatch" and (env("NIGHTLY") == "true" or ref in ("refs/heads/main", "refs/heads/sdk-bump")):
        return LATE
    return BRANCH


def runs_before(rank):
    """Other runs of build.yml that wait or run and rank before `rank`."""
    repo = env("GITHUB_REPOSITORY")
    runs = get(f"/repos/{repo}/actions/workflows/build.yml/runs?per_page=50", env("RUNS_JSON"))
    found = []
    for run in runs["workflow_runs"]:
        if str(run["id"]) == env("GITHUB_RUN_ID") or run["status"] not in ACTIVE:
            continue
        theirs = rank_of_run(run)
        if theirs is not None and theirs < rank:
            found.append(run)
    return found


def release_runs():
    """The release runs of build.yml that wait or run, other than this run."""
    return runs_before(MAIN)


def on_a_mac(run):
    """True once every test shard of the release run has started (or ended)."""
    repo = env("GITHUB_REPOSITORY")
    hook = os.path.join(env("JOBS_DIR"), f"{run['id']}.json") if env("JOBS_DIR") else ""
    jobs = get(f"/repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100", hook)["jobs"]
    shards = [j for j in jobs if SHARD.match(j["name"])]
    return bool(shards) and all(j["status"] in ("in_progress", "completed") for j in shards)


def answer(busy, reason):
    print(reason, file=sys.stderr)
    print("release=" + ("busy" if busy else "free"))
    return 0


def exempt():
    event, ref = env("GITHUB_EVENT_NAME"), env("GITHUB_REF")
    if event not in ("push", "pull_request", "workflow_dispatch"):
        return f"event {event or 'none'}: not held back"
    if ref.startswith("refs/tags/"):
        return f"{ref}: a release run itself"
    if event == "pull_request" and env("HEAD_REPO") != env("GITHUB_REPOSITORY"):
        return f"pull request from {env('HEAD_REPO') or 'an unknown repository'}: runs on GitHub's Macs"
    return ""


def nightly():
    try:
        runs = release_runs()
    except Exception as e:  # in doubt the night runs
        return answer(False, f"no answer from GitHub ({type(e).__name__}): the night runs")
    if not runs:
        return answer(False, "no release run waits or runs: the night runs")
    names = ", ".join(f"{r['head_branch']} ({r['html_url']})" for r in runs)
    line = f"Skipped: the release run {names} waits or runs, and goes first. This night did not test; it is not green."
    summary(line)
    return answer(True, line)


def wait():
    """Wait while a run of a higher rank waits for a Mac: at most MAX_WAIT seconds (default 60
    minutes, for both places together: WAITED is what the pick already waited), then go on.
    Prints release=busy|free (busy: gave up waiting) and waited=<seconds>."""
    why = exempt()
    if why:
        print("waited=0")
        return answer(False, why)
    rank = own_rank()
    limit = int(env("MAX_WAIT", "3600")) - int(env("WAITED", "0") or 0)
    poll = int(env("POLL", "60"))
    start, slept = time.time(), False
    while True:
        try:
            waiting = [r for r in runs_before(rank) if not on_a_mac(r)]
        except Exception as e:  # in doubt the run goes on
            print(f"waited={int(time.time() - start)}")
            return answer(False, f"no answer from GitHub ({type(e).__name__}): goes on")
        waited = int(time.time() - start)
        if not waiting:
            if slept:
                summary(f"Waited {waited // 60} min for a run that goes first to reach the Macs.")
            print(f"waited={waited}")
            return answer(False, f"no run before {NAMES[rank]} waits for a Mac" + (f" (waited {waited} s)" if slept else ""))
        first = waiting[0]
        what = f"{NAMES[rank_of_run(first)]} ({first['head_branch']}, {first.get('html_url', '')})"
        if waited >= limit:
            line = f"Waited {waited // 60} min for {what}; goes on now."
            summary(line)
            print(f"waited={waited}")
            return answer(True, line)
        print(f"waiting for {what} to reach the Macs", file=sys.stderr)
        time.sleep(poll)
        slept = True


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "wait":
        sys.exit(wait())
    if mode == "nightly":
        sys.exit(nightly())
    sys.exit("usage: ci-release-first.py wait|nightly")
