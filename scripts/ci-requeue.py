#!/usr/bin/env python3
"""Rerun the jobs of a finished run that a Mac dropped (docs/mac-runner.md, "A Mac in use").
Called by requeue.yml when a run of "Build", "Performance" or "Nightly iPad tests" ends in failure.

When somebody uses the Mac Studio, studio-switch.sh stops its runners; each cancels its job,
which fails with "The runner has received a shutdown signal". A runner that dies harder leaves
"lost communication with the server". Such a job did not fail on its own merits: this reruns
the run's failed jobs (and the jobs after them) through the API. A run that also has a job that
failed for any other reason is left alone, so a real red test stays red, and so is a run a later
run of the same branch has overtaken.

**How often** (2026-12-30): a run whose dropped jobs all ran on the Mac Studio is rerun as often as
it takes, up to 20 attempts, because somebody at the Mac must never leave a run red. From the
fourth attempt on the workflows send these jobs to the MacBook Pro, which nobody's work stops, so
that bound is only a guard against a loop. Every other dropped job is rerun at most twice per run.

**A job that never got a Mac counts too** (#591): GitHub cancels a job its hosted Mac image did
not take within about 15 minutes ("The job was not acquired by Runner of type hosted"). The run
ends in failure, the job as cancelled. From 22 to 25 December 2026 nine pushes to main lost
their performance numbers that way. A job cancelled by hand or by a newer push has no such line
and stays as it is.

    ci-requeue.py <run id>

Environment: GITHUB_REPOSITORY, GITHUB_TOKEN. Test hooks: RUN_JSON, RUNS_JSON, JOBS_JSON, ANNOTATIONS_DIR
(a file <job id>.json per job), NO_RERUN=1. Prints `requeue=yes|no` and the reason on stderr.
"""
import json
import os
import re
import sys
import urllib.request

API = "https://api.github.com"
DROPPED = ("received a shutdown signal", "lost communication with the server")
NO_MAC = "was not acquired by runner"
MAX_ATTEMPT = 2  # the first run and its first rerun may be dropped: three attempts in all
YIELDS = "mac-studio"  # this Mac's runners (<label>, <label>-2 …) stop whenever somebody uses it
MAX_YIELDED = 19


def env(name):
    return os.environ.get(name, "")


def call(path, method="GET"):
    req = urllib.request.Request(API + path, method=method, headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"),
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    with urllib.request.urlopen(req, timeout=20) as r:
        body = r.read()
    return json.loads(body) if body else {}


def get(path, hook):
    if hook:
        with open(hook) as f:
            return json.load(f)
    return call(path)


def answer(yes, reason):
    print(reason, file=sys.stderr)
    print("requeue=" + ("yes" if yes else "no"))
    return yes


def decide(repo, run_id):
    run = get(f"/repos/{repo}/actions/runs/{run_id}", env("RUN_JSON"))
    if run.get("conclusion") != "failure":
        return answer(False, f"run {run_id} ended {run.get('conclusion')}")
    attempt = run.get("run_attempt", 1)
    if attempt > MAX_YIELDED:
        return answer(False, f"run {run_id} is on attempt {attempt}; no more reruns")
    later = get(f"/repos/{repo}/actions/workflows/{run.get('workflow_id')}/runs?branch={run.get('head_branch')}"
                f"&event={run.get('event')}&per_page=30", env("RUNS_JSON"))["workflow_runs"]
    if any(r["run_number"] > run.get("run_number", 0) and r.get("conclusion") not in ("cancelled", "skipped")
           for r in later):
        return answer(False, f"a later run on {run.get('head_branch')} holds these commits")
    jobs = get(f"/repos/{repo}/actions/runs/{run_id}/jobs?filter=latest&per_page=100",
               env("JOBS_JSON"))["jobs"]
    dropped, own = [], []
    for j in jobs:
        if j.get("conclusion") not in ("failure", "cancelled"):
            continue
        hook = os.path.join(env("ANNOTATIONS_DIR"), f"{j['id']}.json") if env("ANNOTATIONS_DIR") else ""
        notes = get(f"/repos/{repo}/check-runs/{j['id']}/annotations", hook)
        text = " ".join(n.get("message", "") for n in notes).lower()
        if j["conclusion"] == "cancelled":
            if NO_MAC in text:
                dropped.append(j)
        else:
            (dropped if any(d in text for d in DROPPED) else own).append(j)
    names = lambda js: ", ".join(f"{j['name']} on {j.get('runner_name') or '?'}" for j in js)
    if own:
        return answer(False, f"failed on its own: {names(own)}")
    if not dropped:
        return answer(False, "no failed job, and none that found no Mac")
    yielded = all(re.fullmatch(YIELDS + r"(-\d+)?", j.get("runner_name") or "") for j in dropped)
    if attempt > MAX_ATTEMPT and not yielded:
        return answer(False, f"run {run_id} is on attempt {attempt}; no more reruns: {names(dropped)}")
    return answer(True, f"dropped by a runner, or never taken by one: {names(dropped)}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: ci-requeue.py <run id>")
    repo, run_id = env("GITHUB_REPOSITORY"), sys.argv[1]
    if decide(repo, run_id) and not env("NO_RERUN"):
        call(f"/repos/{repo}/actions/runs/{run_id}/rerun-failed-jobs", method="POST")
        print("rerun requested", file=sys.stderr)
