#!/usr/bin/env python3
"""No job with write rights or secrets ever reaches a helper Mac (docs/mac-runner.md, "Helper
Macs"). Reads every workflow, aliases expanded, and fails when a job that can run on the label
`helper` has more than read rights, sees a secret, uses an environment or keeps git credentials,
or when the weekly run could start one. Runs in "Test the choice" and by hand:
scripts/mac-runner/test-helper-jobs.py
"""
import glob
import json
import os
import re
import sys

import yaml

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
fails = []


HELPER = re.compile(r"outputs\.helper(?![\w-])")


def labels_helper(value):
    """A runs-on value names the label `helper`, or comes from the pick's helper output."""
    if isinstance(value, list):
        return any(labels_helper(v) for v in value)
    return str(value) == "helper" or bool(HELPER.search(str(value)))


def helper_bound(job):
    """True if the job can run on a helper Mac. Its runs-on names `helper` or the pick's helper
    output; or it is the matrix's runs-on, and that matrix comes from the helper output or lists
    a helper runs-on. (The shards' main matrix never holds one: test-pick-runner.sh.)"""
    runs_on = job.get("runs-on", "")
    if "matrix.runs-on" not in str(runs_on):
        return labels_helper(runs_on)
    matrix = (job.get("strategy") or {}).get("matrix", {})
    if isinstance(matrix, str):
        return bool(HELPER.search(matrix))
    return any(labels_helper(m.get("runs-on", "")) for m in matrix.get("include", []))


helper_jobs = 0
for path in sorted(glob.glob(os.path.join(root, ".github/workflows/*.yml"))):
    with open(path) as f:
        workflow = yaml.safe_load(f)
    name = os.path.relpath(path, root)
    for key, job in (workflow.get("jobs") or {}).items():
        if not helper_bound(job):
            continue
        helper_jobs += 1
        where = f"{name}: job {key}"
        perms = job.get("permissions")
        if not isinstance(perms, dict) or perms.get("contents") != "read" or \
                any(v != "read" for v in perms.values()) or set(perms) - {"contents", "actions"}:
            fails.append(f"{where}: permissions must be contents: read (actions: read at most), are {perms}")
        if "secrets." in json.dumps(job):
            fails.append(f"{where}: sees a secret")
        if "environment" in job:
            fails.append(f"{where}: uses an environment")
        if "uses" in job:
            fails.append(f"{where}: calls a reusable workflow")
        for step in job.get("steps", []):
            if str(step.get("uses", "")).startswith("actions/checkout@") and \
                    str((step.get("with") or {}).get("persist-credentials")).lower() != "false":
                fails.append(f"{where}: checkout keeps git credentials")
        if set(workflow.get(True) or workflow.get("on") or {}) != {"workflow_dispatch"}:
            fails.append(f"{where}: only build.yml's \"Send the shards\" may start it (workflow_dispatch)")
        if not job.get("timeout-minutes") or int(job["timeout-minutes"]) > 90:
            fails.append(f"{where}: needs a time limit of 90 minutes at most")

if helper_jobs == 0:
    fails.append("no job runs on a helper Mac: the check found nothing to check")


def evaluate(expression, event, ref, nightly=False, switch="on"):
    """The HELPER expression as GitHub evaluates it, for one kind of run: `&&` and `||` give back
    a value as in JavaScript, which Python's `and` and `or` do too."""
    code = expression.strip()
    code = re.sub(r"^\$\{\{|\}\}$", "", code)
    code = re.sub(r"startsWith\(([^,]+),\s*([^)]+)\)", r"(\1).startswith(\2)", code)
    code = code.replace("&&", " and ").replace("||", " or ").replace("!=", " != ")
    names = {"github.event_name": repr(event), "github.ref": repr(ref),
             "inputs.nightly": repr(nightly), "vars.HELPER_SHARDS": repr(switch)}
    for name, value in names.items():
        code = code.replace(name, value)
    return eval(code, {"__builtins__": {}})


# **Which runs may reach a helper** (2026-12-28: the first trial went past it, its pull request's
# ref is refs/pull/<n>/merge). The expression from build.yml, for each kind of run.
build = yaml.safe_load(open(os.path.join(root, ".github/workflows/build.yml")))
helper_env = [step["env"]["HELPER"] for job in build["jobs"].values() for step in job.get("steps", [])
              if isinstance(step.get("env"), dict) and "HELPER" in step["env"]]
# "Send the shards" and "Send the core paths" set it, both the same way.
if len(helper_env) != 2 or len(set(helper_env)) != 1:
    fails.append(f"build.yml: {len(helper_env)} steps set HELPER, {len(set(helper_env))} ways; expected two, the same")
else:
    for want, event, ref, nightly, what in [
            ("on", "pull_request", "refs/pull/674/merge", False, "a pull request"),
            ("on", "workflow_dispatch", "refs/heads/main", True, "the nightly run"),
            ("on", "workflow_dispatch", "refs/heads/ai/x", False, "a hand run on a branch"),
            ("on", "workflow_dispatch", "refs/heads/main", False, "a hand run on main"),
            ("on", "workflow_dispatch", "refs/tags/v1.3.0", False, "a hand run on a tag"),
            ("on", "push", "refs/heads/main", False, "a push to main (a smoke run gets none, pick-runner.sh)"),
            ("on", "push", "refs/tags/v1.3.0", False, "a release tag"),
            ("", "schedule", "refs/heads/main", False, "the weekly run")]:
        got = evaluate(helper_env[0], event, ref, nightly)
        if (got or "") != want:
            fails.append(f"HELPER for {what}: want {want!r}, got {got!r}")
        else:
            print(f"ok   HELPER for {what}: {want or 'none'}")
    if evaluate(helper_env[0], "pull_request", "refs/pull/1/merge", switch="") not in ("", None):
        fails.append("HELPER for a pull request with the switch off: not empty")
for f in fails:
    print("FAIL " + f)
print(f"{helper_jobs} helper job(s) checked, " + ("all passed" if not fails else f"{len(fails)} failed"))
sys.exit(1 if fails else 0)
