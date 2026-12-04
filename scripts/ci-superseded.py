#!/usr/bin/env python3
"""Cancel this workflow run when a later one makes it pointless (docs/mac-runner.md, "Runs
that merge"). Thorsten, 2026-12-03: abort a run that is a minute old or younger in favour of a
later one, and merge later runs into one while they have not started.

    ci-superseded.py wait     the first job of build.yml and perf.yml: on a push to main, waits
                              until the run is 60 seconds old, then checks
    ci-superseded.py check    the first step of "Build" on the Mac: checks at once
    ci-superseded.py closed   the first step of each test shard: only a closed pull request

A run is superseded when
  - its pull request is closed or merged (every mode), or
  - a later run of the same workflow, for the same branch and event, exists and was not
    cancelled or skipped (wait and check). It holds the same commits and more. On a branch
    GitHub's concurrency group already cancels the older run; on main it does not, because a
    run in progress there is kept (build.yml, concurrency), so this is what merges main's
    pushes: the later run starts once this one is cancelled.

A superseded run cancels itself through the API and the step fails if the cancel has not
landed after 60 seconds. Any API error counts as not superseded: the run goes on.

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_TOKEN, GITHUB_EVENT_NAME, GITHUB_REF_NAME
(for a pull request the head branch, GITHUB_HEAD_REF), PR_NUMBER (pull requests).
Test hooks: RUN_JSON, RUNS_JSON, PR_JSON (files with the API's answers), NOW (epoch seconds),
NO_CANCEL=1. Prints `superseded=yes|no` for $GITHUB_OUTPUT and the reason on stderr.
"""
import json
import os
import sys
import time
import urllib.request
from datetime import datetime

API = "https://api.github.com"
WAIT_SECONDS = 60


def env(name, default=""):
    return os.environ.get(name, default)


def get(path, hook):
    if env(hook):
        with open(env(hook)) as f:
            return json.load(f)
    req = urllib.request.Request(API + path, headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"),
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)


def epoch(stamp):
    return datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ").timestamp() if stamp else 0


def now():
    return float(env("NOW")) if env("NOW") else time.time()


def answer(superseded, reason):
    print(reason, file=sys.stderr)
    print("superseded=" + ("yes" if superseded else "no"))
    return superseded


def decide(mode):
    repo, run_id, event = env("GITHUB_REPOSITORY"), env("GITHUB_RUN_ID"), env("GITHUB_EVENT_NAME")
    if event not in ("push", "pull_request"):
        return answer(False, f"event {event or 'none'}: runs as it is")
    try:
        if event == "pull_request" and env("PR_NUMBER"):
            pr = get(f"/repos/{repo}/pulls/{env('PR_NUMBER')}", "PR_JSON")
            if pr.get("state") != "open":
                how = "merged" if pr.get("merged_at") else "closed"
                return answer(True, f"pull request #{env('PR_NUMBER')} is {how}")
        if mode == "closed":
            return answer(False, "pull request open (or none)")
        run = get(f"/repos/{repo}/actions/runs/{run_id}", "RUN_JSON")
        if mode == "wait" and event == "push" and not env("NOW"):
            left = epoch(run.get("created_at")) + WAIT_SECONDS - now()
            if left > 0:
                print(f"waiting {left:.0f} s for later pushes", file=sys.stderr)
                time.sleep(left)
        branch = env("GITHUB_HEAD_REF") or env("GITHUB_REF_NAME")
        workflow = run["workflow_id"]
        runs = get(f"/repos/{repo}/actions/workflows/{workflow}/runs?branch={branch}&event={event}&per_page=30",
                   "RUNS_JSON")["workflow_runs"]
    except Exception as e:  # noqa: BLE001 - any failure means: go on
        return answer(False, f"GitHub's API did not answer ({e}); the run goes on")
    later = [r for r in runs
             if r["run_number"] > run["run_number"] and r.get("conclusion") not in ("cancelled", "skipped")
             and r.get("head_branch") == branch and r.get("event") == event]
    if later:
        newest = max(later, key=lambda r: r["run_number"])
        return answer(True, f"run {newest['run_number']} ({newest['head_sha'][:7]}, {newest['status']}) "
                            f"is later on {branch}; it holds this one's commits")
    return answer(False, f"no later run on {branch}")


def cancel():
    repo, run_id = env("GITHUB_REPOSITORY"), env("GITHUB_RUN_ID")
    req = urllib.request.Request(f"{API}/repos/{repo}/actions/runs/{run_id}/cancel", method="POST", headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"),
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    try:
        urllib.request.urlopen(req, timeout=20).close()
    except Exception as e:  # noqa: BLE001
        print(f"cancel failed ({e}); the run goes on", file=sys.stderr)
        return
    print("cancelled; waiting for GitHub to stop this job", file=sys.stderr)
    time.sleep(60)
    sys.exit(1)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    if mode not in ("wait", "check", "closed"):
        sys.exit("usage: ci-superseded.py wait|check|closed")
    if decide(mode) and not env("NO_CANCEL"):
        sys.stdout.flush()
        cancel()
