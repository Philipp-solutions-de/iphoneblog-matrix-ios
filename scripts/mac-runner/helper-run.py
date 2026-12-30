#!/usr/bin/env python3
"""A helper Mac's unit tests (docs/mac-runner.md, "A helper Mac's unit tests"): start them for this
run of build.yml, and later say whether they are green.

    helper-run.py start     starts helper.yml on main for this run, prints `started=yes`
    helper-run.py verdict   prints `green` when the unit tests ran there and passed, else nothing;
                            the reason goes to stderr. One look, no waiting, and it never fails:
                            whatever goes wrong, shard 1 runs the tests itself

helper.yml's run carries this run's number in its title, which is how verdict finds it.

Environment: GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_SHA, BUILD_XCODE (start: the Xcode that built
the products, which the helper Mac must have too), GITHUB_TOKEN (start: actions: write;
verdict: actions: read). Test hooks: RUNS_JSON and JOBS_JSON, files with the API's answers.
"""
import json
import os
import sys
import urllib.request

WORKFLOW = "helper.yml"
STEP = "Unit tests"


def env(name):
    return os.environ.get(name, "")


def title(run):
    return f"Helper Mac: unit tests for run {run}"


def api(path, body=None, hook=""):
    if env(hook):
        with open(env(hook)) as f:
            return json.load(f)
    request = urllib.request.Request(
        f"https://api.github.com/repos/{env('GITHUB_REPOSITORY')}/actions/{path}",
        data=json.dumps(body).encode() if body else None,
        headers={"Authorization": "Bearer " + env("GITHUB_TOKEN"), "Accept": "application/vnd.github+json",
                 "X-GitHub-Api-Version": "2022-11-28"})
    with urllib.request.urlopen(request, timeout=20) as answer:
        return json.loads(answer.read() or b"{}")


def start():
    api(f"workflows/{WORKFLOW}/dispatches",
        {"ref": "main", "inputs": {"run": env("GITHUB_RUN_ID"), "sha": env("GITHUB_SHA"), "xcode": env("BUILD_XCODE")}})
    print("started=yes")


def verdict():
    """(green, reason)"""
    runs = api(f"workflows/{WORKFLOW}/runs?event=workflow_dispatch&branch=main&per_page=50", hook="RUNS_JSON")["workflow_runs"]
    run = next((r for r in runs if r["display_title"] == title(env("GITHUB_RUN_ID"))), None)
    if run is None:
        return False, "it has no run for this one"
    for job in api(f"runs/{run['id']}/jobs", hook="JOBS_JSON")["jobs"]:
        for step in job.get("steps") or []:
            if step["name"] == STEP and step.get("status") == "completed":
                return step.get("conclusion") == "success", f"its unit tests: {step.get('conclusion')} ({run.get('html_url', '')})"
    return False, f"not done, the run is {run['status']} ({run.get('html_url', '')})"


def main():
    if sys.argv[1:] == ["start"]:
        return start()
    if sys.argv[1:] != ["verdict"]:
        sys.exit(__doc__)
    try:
        green, reason = verdict()
    except Exception as error:  # noqa: BLE001 - any trouble means: test here
        green, reason = False, f"GitHub's API gave no usable answer ({type(error).__name__})"
    print(f"Helper Mac: {reason}. " + ("Not run again here." if green else "They run here."), file=sys.stderr)
    if green:
        print("green")


if __name__ == "__main__":
    main()
