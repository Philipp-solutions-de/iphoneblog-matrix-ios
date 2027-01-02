#!/usr/bin/env python3
"""The core gate of a release run (docs/releasing.md, "The core gate"): decide, and wait for it.

    ci-core-gate.py decide   job "Pick a runner": prints `gate=yes|no` (do the core paths run as a
                             gate?) and `upload-after=core|full` (what the live app's upload waits
                             for), the reason on stderr
    ci-core-gate.py wait     job "Send the shards" of a release run whose upload waits for the
                             core gate: waits until the gate's jobs have ended, green or not, so
                             that the full suite never takes a Mac's simulator before the gate

**The switch is the repository variable RELEASE_GATE.** `core`: the upload waits for the core gate
and the full suite follows. Anything else, or no such variable: the upload waits for the full
suite and a release run has no gate. Read once, at the start of the run, so a change meanwhile can
never lead to two uploads or to none. Without one of our Macs the full suite decides, whatever the
switch says: on GitHub's Mac the gate would take hours.

A hand run with tests=core runs the gate alone, on a branch, and uploads nothing.

Environment. decide: EVENT_NAME, REF, INPUT_TESTS, WHERE (mac or hosted), RELEASE_GATE. wait:
GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_TOKEN (actions: read), MAX_WAIT and POLL (seconds).
Test hook: JOBS_JSON, a file with the API's answer. In doubt `wait` ends and the full suite starts.
"""
import json
import os
import re
import sys
import time
import urllib.request

GATE = "Core paths"   # build.yml's name for the called workflow: "Core paths", "Core paths / Part 1 of 2"


def env(name, default=""):
    return os.environ.get(name) or default


def decide():
    """(gate, upload after, reason)"""
    event, ref, where = env("EVENT_NAME"), env("REF"), env("WHERE")
    if event == "workflow_dispatch" and env("INPUT_TESTS") == "core":
        if not ref.startswith("refs/heads/") or ref == "refs/heads/main":
            sys.exit("the core paths alone run on a branch, not on main or a tag")
        if where != "mac":
            sys.exit("the core paths alone need one of our Macs, and none is online")
        return "yes", "full", "the core paths alone, by hand; nothing is uploaded"
    if event != "push" or not re.match(r"refs/tags/v", ref):
        return "no", "full", "no release run: no core gate"
    if env("RELEASE_GATE") != "core":
        return "no", "full", "the upload waits for the full suite (RELEASE_GATE is not core)"
    if where != "mac":
        return "no", "full", "the upload waits for the full suite: none of our Macs is online for the core gate"
    return "yes", "core", "the upload waits for the core gate (RELEASE_GATE=core); the full suite follows"


def jobs():
    if env("JOBS_JSON"):
        with open(env("JOBS_JSON")) as f:
            return json.load(f)["jobs"]
    request = urllib.request.Request(
        f"https://api.github.com/repos/{env('GITHUB_REPOSITORY')}/actions/runs/{env('GITHUB_RUN_ID')}/jobs?per_page=100",
        headers={"Authorization": "Bearer " + env("GITHUB_TOKEN"), "Accept": "application/vnd.github+json",
                 "X-GitHub-Api-Version": "2022-11-28"})
    with urllib.request.urlopen(request, timeout=20) as answer:
        return json.load(answer)["jobs"]


def wait():
    limit, poll = int(env("MAX_WAIT", "7200")), int(env("POLL", "30"))
    start, errors = time.time(), 0
    while True:
        waited = int(time.time() - start)
        try:
            gate = [j for j in jobs() if j["name"] == GATE or j["name"].startswith(GATE + " / ")]
            errors = 0
            if gate and all(j["status"] == "completed" for j in gate):
                return f"the core gate ended after {waited // 60} min of waiting: " + \
                    ", ".join(f"{j['name']} {j.get('conclusion')}" for j in gate)
        except Exception as error:  # noqa: BLE001 - one bad answer is no answer yet
            errors += 1
            if errors >= 5:
                return f"no usable answer from GitHub ({type(error).__name__}): the full suite starts now"
        if waited >= limit:
            return f"waited {waited // 60} min for the core gate: the full suite starts now"
        time.sleep(poll)


if __name__ == "__main__":
    if sys.argv[1:] == ["decide"]:
        gate, after, reason = decide()
        print(f"gate={gate}\nupload-after={after}")
        print(reason, file=sys.stderr)
    elif sys.argv[1:] == ["wait"]:
        print(wait())
    else:
        sys.exit(__doc__)
