#!/usr/bin/env python3
"""No job with write rights or secrets ever reaches a helper Mac (docs/mac-runner.md, "Helper
Macs"). Reads every workflow, aliases expanded, and fails when a job that can run on the label
`helper` has more than read rights, sees a secret, uses an environment or keeps git credentials,
or when its steps are not the test shard's own. Runs in "Test the choice" and by hand:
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
        test = (workflow.get("jobs") or {}).get("test")
        if not test or job.get("steps") != test.get("steps"):
            fails.append(f"{where}: its steps are not the test shard's own (share them with an alias)")
        if not job.get("timeout-minutes") or int(job["timeout-minutes"]) > 90:
            fails.append(f"{where}: needs a time limit of 90 minutes at most")

if helper_jobs == 0:
    fails.append("no job runs on a helper Mac: the check found nothing to check")
for f in fails:
    print("FAIL " + f)
print(f"{helper_jobs} helper job(s) checked, " + ("all passed" if not fails else f"{len(fails)} failed"))
sys.exit(1 if fails else 0)
