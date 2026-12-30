#!/usr/bin/env python3
"""Watch a helper Mac's shard and say what its required check "Tests (N/4)" must do.

Job "Watch the helper Mac's shard" in build.yml (docs/mac-runner.md, "A helper Mac's shard").
The helper's job "Tests (N/4) on a helper Mac" has no write rights and no say of its own: this
script reads its state from GitHub's API until one of these is true, and prints
`verdict=green|red|again` for $GITHUB_OUTPUT, the reason to stderr:

  green  its UI tests ran and passed
  red    its UI tests ran and something was red: that counts, as on any Mac
  again  no UI test ran there (it never took the job in QUEUE_LIMIT, ran past RUN_LIMIT, was
         cancelled, lost its runner, or its simulator never launched the app): the shard runs
         once more on our Macs

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT, GITHUB_TOKEN (actions: read),
SHARD, QUEUE_LIMIT and RUN_LIMIT in seconds (default 900 and 4200), POLL (default 30).
Test hooks: JOBS_JSON (a file with the API's answer), NOW (epoch seconds), POLL=0.
"""
import datetime
import json
import os
import sys
import time
import urllib.request


def env(name, default=""):
    return os.environ.get(name, default)


def epoch(stamp):
    return datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp() if stamp else None


def now():
    return float(env("NOW")) if env("NOW") else time.time()


def jobs():
    if env("JOBS_JSON"):
        with open(env("JOBS_JSON")) as f:
            return json.load(f)["jobs"]
    url = (f"https://api.github.com/repos/{env('GITHUB_REPOSITORY')}/actions/runs/{env('GITHUB_RUN_ID')}"
           f"/attempts/{env('GITHUB_RUN_ATTEMPT', '1')}/jobs?per_page=100")
    req = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"),
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)["jobs"]


def judge(job, started_watch):
    """One look: (verdict, reason), or None to look again later."""
    queue_limit, run_limit = float(env("QUEUE_LIMIT", "900")), float(env("RUN_LIMIT", "4200"))
    if job is None:
        if now() - started_watch > queue_limit:
            return "again", f"the helper's job did not appear in {queue_limit / 60:.0f} minutes"
        return None
    if job["status"] != "completed":
        if job["status"] != "in_progress" or not job.get("started_at"):
            waited = now() - (epoch(job.get("created_at")) or started_watch)
            if waited > queue_limit:
                return "again", f"no helper Mac took the shard in {queue_limit / 60:.0f} minutes"
            return None
        if now() - epoch(job["started_at"]) > run_limit:
            return "again", f"the helper Mac ran past {run_limit / 60:.0f} minutes"
        return None
    ui = next((s for s in job.get("steps", []) if s["name"] == "UI tests"), None)
    if ui and ui.get("conclusion") == "success":
        return "green", f"UI tests green on {job.get('runner_name') or 'a helper Mac'}"
    if ui and ui.get("conclusion") == "failure":
        return "red", f"UI tests red on {job.get('runner_name') or 'a helper Mac'}: that counts"
    return "again", (f"no UI test ran on the helper Mac (job {job.get('conclusion')}, "
                     f"UI tests {ui.get('conclusion') if ui else 'never reached'})")


def main():
    name = f"Tests ({env('SHARD')}/4) on a helper Mac"
    started_watch, poll = now(), float(env("POLL", "30"))
    while True:
        try:
            job = next((j for j in jobs() if j["name"] == name), None)
        except Exception as e:  # noqa: BLE001 - the API may hiccup; the limits still hold
            print(f"GitHub's API did not answer ({e}); looking again", file=sys.stderr)
            job = None
        answer = judge(job, started_watch)
        if answer:
            verdict, reason = answer
            print(f"{name}: {reason}", file=sys.stderr)
            print(f"verdict={verdict}")
            return
        if poll <= 0:
            print("verdict=")  # test hook: one look only, nothing decided yet
            return
        time.sleep(poll)


if __name__ == "__main__":
    main()
