#!/usr/bin/env python3
"""Were the unit tests and the sign-in test green for exactly this commit already? A run of named
tests then leaves them out (docs/mac-runner.md, "Named UI tests").

Looks for a green run of build.yml on this commit whose shard 1 ran both steps to success; a run
that left them out itself does not count. A pull request's run tests the branch merged into main,
so it counts only while the commit contains all of main: then the two are the same files.

Prints `green=yes` and `run=<url>`, or nothing; the reason goes to stderr. It never fails: without
a clear answer the tests run as before.

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_SHA, GITHUB_TOKEN (actions: read, contents:
read). Test hooks: RUNS_JSON, COMPARE_JSON (files) and JOBS_DIR (a folder with <run id>.json).
"""
import json
import os
import sys
import urllib.request

STEPS = ("Unit tests", "Sign-in test")


def env(name):
    return os.environ.get(name, "")


def get(path, hook):
    if hook:
        with open(hook) as f:
            return json.load(f)
    request = urllib.request.Request(f"https://api.github.com/repos/{env('GITHUB_REPOSITORY')}/{path}", headers={
        "Authorization": "Bearer " + env("GITHUB_TOKEN"), "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28"})
    with urllib.request.urlopen(request, timeout=20) as answer:
        return json.load(answer)


def has_all_of_main():
    return get(f"compare/main...{env('GITHUB_SHA')}", env("COMPARE_JSON"))["behind_by"] == 0


def same_files(run):
    """Did the run test this commit's own files, on a branch of this repository?"""
    if run["head_sha"] != env("GITHUB_SHA") or (run.get("head_repository") or {}).get("full_name") != env("GITHUB_REPOSITORY"):
        return False
    if run["event"] in ("workflow_dispatch", "push"):
        return True
    bases = {p["base"]["ref"] for p in run.get("pull_requests") or []}
    return run["event"] == "pull_request" and bases == {"main"} and has_all_of_main()


def ran_both(run):
    hook = os.path.join(env("JOBS_DIR"), f"{run['id']}.json") if env("JOBS_DIR") else ""
    for job in get(f"actions/runs/{run['id']}/jobs?per_page=100", hook)["jobs"]:
        green = {s["name"] for s in job.get("steps") or [] if s.get("conclusion") == "success"}
        if job.get("conclusion") == "success" and green.issuperset(STEPS):
            return True
    return False


def main():
    try:
        runs = get(f"actions/workflows/build.yml/runs?head_sha={env('GITHUB_SHA')}&status=success&per_page=50", env("RUNS_JSON"))["workflow_runs"]
        for run in runs:
            if run.get("conclusion") == "success" and str(run["id"]) != env("GITHUB_RUN_ID") and same_files(run) and ran_both(run):
                print(f"green=yes\nrun={run['html_url']}")
                print(f"Unit and sign-in tests: left out, green for this commit in {run['html_url']}", file=sys.stderr)
                return
        print("Unit and sign-in tests: they run here, no green run of this commit had them", file=sys.stderr)
    except Exception as error:  # noqa: BLE001 - in doubt they run
        print(f"Unit and sign-in tests: they run here, GitHub's API gave no usable answer ({type(error).__name__})", file=sys.stderr)


if __name__ == "__main__":
    main()
