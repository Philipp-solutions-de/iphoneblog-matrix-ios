#!/usr/bin/env python3
"""A release run goes first on the Macs (docs/mac-runner.md, "A release run goes first").

A release run is a run of build.yml for a tag v… (a release candidate). GitHub hands a free Mac
instance to whichever job waits, with no rank, so a release run stood behind every run queued
before it: in rc6 its first shard waited 65 minutes. The runners and labels stay as they are;
instead other runs hold back before they queue for a Mac.

    ci-release-first.py wait     job "Pick a runner" of build.yml, before the pick: while a
                                 release run waits or runs and its test jobs are not all on a
                                 Mac yet, this run waits here, on GitHub's free Ubuntu runner, at
                                 most MAX_WAIT seconds (default 40 minutes), then goes on
    ci-release-first.py nightly  nightly.yml and ipad-nightly.yml: prints release=busy while a
                                 release run waits or runs; the night then skips, and its page
                                 says why

Never held back: a release run itself, main (the beta upload goes first), a pull request from a
fork (it runs on GitHub's Macs and never reaches ours) and events other than push,
pull_request and workflow_dispatch. Nothing is cancelled. Any API error, or an answer this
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


def release_runs():
    """The release runs of build.yml that wait or run, other than this run."""
    repo = env("GITHUB_REPOSITORY")
    runs = get(f"/repos/{repo}/actions/workflows/build.yml/runs?per_page=50", env("RUNS_JSON"))
    found = []
    for run in runs["workflow_runs"]:
        if str(run["id"]) == env("GITHUB_RUN_ID"):
            continue
        if run["event"] == "push" and TAG.match(run["head_branch"] or "") and run["status"] in ACTIVE:
            found.append(run)
    return found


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
    if ref == "refs/heads/main":
        return "main: its beta upload goes first"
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
    why = exempt()
    if why:
        return answer(False, why)
    limit, poll = int(env("MAX_WAIT", "2400")), int(env("POLL", "60"))
    start, slept = time.time(), False
    while True:
        try:
            waiting = [r for r in release_runs() if not on_a_mac(r)]
        except Exception as e:  # in doubt the run goes on
            return answer(False, f"no answer from GitHub ({type(e).__name__}): goes on")
        waited = int(time.time() - start)
        if not waiting:
            if slept:
                summary(f"Waited {waited // 60} min for a release run to reach the Macs.")
            return answer(False, "no release run waits for a Mac" + (f" (waited {waited} s)" if slept else ""))
        if waited >= limit:
            line = f"Waited {waited // 60} min for {waiting[0]['head_branch']}; goes on now."
            summary(line)
            return answer(True, line)
        print(f"waiting for the release run {waiting[0]['head_branch']} to reach the Macs", file=sys.stderr)
        time.sleep(poll)
        slept = True


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "wait":
        sys.exit(wait())
    if mode == "nightly":
        sys.exit(nightly())
    sys.exit("usage: ci-release-first.py wait|nightly")
