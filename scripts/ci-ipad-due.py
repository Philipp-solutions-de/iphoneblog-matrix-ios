#!/usr/bin/env python3
"""Is a nightly iPad run due? (.github/workflows/ipad-nightly.yml, docs/mac-runner.md, "Nightly
iPad run")

A scheduled slot skips only when the job "iPad tests" of another run on main
  - passed on main's present commit, or
  - started in the last 20 hours: one run a day at most.

**Only a job that tested counts.** A job that broke off before its step "UI tests on the iPad"
ended (the Mac lost GitHub while building, on 2026-12-29) tested nothing: the next slot runs. A
job still running counts, and so does one whose tests ended red: its issue is open.

**The job counts, not the run.** A slot that skips ends as a green run too. Counting green runs,
each skipped slot made the next one skip, and from 2026-12-18 to 2026-12-25 none of 24 scheduled
runs tested anything. A hand start always runs. Any API error counts as due: a skip needs proof.

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_TOKEN, GITHUB_EVENT_NAME, GITHUB_STEP_SUMMARY.
Test hooks: API_DIR (head.json, runs.json, jobs-<run id>.json in place of the API), NOW (epoch
seconds). Prints `run=true|false` for $GITHUB_OUTPUT; a skip's reason goes to the run's page.
"""
import json
import os
import sys
import time
import urllib.request
from datetime import datetime, timezone

API = "https://api.github.com"
WORKFLOW = "ipad-nightly.yml"
JOB = "iPad tests"
STEP = "UI tests on the iPad"
HOURS = 20


def env(name, default=""):
    return os.environ.get(name, default)


def get(path, name):
    if env("API_DIR"):
        with open(os.path.join(env("API_DIR"), name)) as f:
            return json.load(f)
    req = urllib.request.Request(f"{API}/repos/{env('GITHUB_REPOSITORY')}/{path}", headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"),
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)


def epoch(stamp):
    return datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()


def tested(job):
    """Still running, or its test step ended, passed or failed. A job that broke off before (a
    build that failed, a Mac that lost GitHub) tested nothing."""
    if job["conclusion"] is None:
        return True
    step = next((s for s in job.get("steps") or [] if s["name"] == STEP), None)
    return step is not None and step["conclusion"] in ("success", "failure")


def test_job(run):
    """The run's "iPad tests" job if it tested or still may, None if it was skipped, cancelled or
    broke off before its tests."""
    jobs = get(f"actions/runs/{run['id']}/jobs?per_page=30", f"jobs-{run['id']}.json")["jobs"]
    return next((j for j in jobs if j["name"] == JOB and j["conclusion"] not in ("skipped", "cancelled")
                 and tested(j)), None)


def reason_to_skip():
    """Why this slot skips, or None when a run is due."""
    if env("GITHUB_EVENT_NAME") != "schedule":
        return None
    now = float(env("NOW")) if env("NOW") else time.time()
    head = get("commits/main", "head.json")["sha"]
    runs = get(f"actions/workflows/{WORKFLOW}/runs?branch=main&per_page=100", "runs.json")["workflow_runs"]
    for run in runs:
        on_head = run["head_sha"] == head
        recent = now - epoch(run["created_at"]) < HOURS * 3600
        if str(run["id"]) == env("GITHUB_RUN_ID") or run["conclusion"] == "cancelled" or not (on_head or recent):
            continue
        job = test_job(run)
        if job and on_head and job["conclusion"] == "success":
            return f"main ({head[:8]}) already passed the iPad tests: {run['html_url']}"
        if job and recent:
            return f"the iPad tests already ran in the last {HOURS} hours: {run['html_url']}"
    return None


def main():
    try:
        reason = reason_to_skip()
    except Exception as e:  # noqa: BLE001 - whatever goes wrong here, the tests run
        print(f"cannot tell ({e!r}); running the tests", file=sys.stderr)
        reason = None
    if reason:
        # A notice stands on the run's page, so a green run without tests says so itself.
        print(f"::notice title=No iPad tests in this run::{reason}", file=sys.stderr)
        if env("GITHUB_STEP_SUMMARY"):
            with open(env("GITHUB_STEP_SUMMARY"), "a") as f:
                f.write(f"**No iPad tests in this run:** {reason}\n")
    print("run=" + ("false" if reason else "true"))


if __name__ == "__main__":
    main()
