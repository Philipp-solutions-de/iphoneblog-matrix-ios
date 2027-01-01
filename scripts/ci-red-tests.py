#!/usr/bin/env python3
"""One issue for each test that was red in the nightly run (#638), so that none is forgotten.

    scripts/ci-red-tests.py [--dry-run]     in build.yml, job "An issue for each red test"

Reads the logs of this run's test jobs (testlog.py). Per test:
- **red** (also alone, or killed without a result, or stopped at its time limit): an issue
  "Red at night: <test>", or a line in the one it already has. A closed one is opened again.
- **green only on a later try**: a line in its issue, if it has an open one. Alone it gets none
  (AGENTS.md, "A red test is first a question about the test"): first-try.py counts it.
More than MAX_ISSUES red tests in one night have one cause, so they get one issue together.

**The repository is public**: an issue holds the test's name, the run's link and the first failed
line. That line loses folders, addresses, user and room IDs and ScreenReport's list, and stands in a code block, so a
name in it calls nobody.

Who looks: our agents, and the issue says so. It names and assigns nobody: a person hears of it only
when it turns out to be a fault in the app.
Runs the GITHUB_RUN_ID of GITHUB_REPOSITORY; GH_TOKEN needs issues: write and actions: read.
"""
import json
import os
import re
import sys

import testlog

LABEL = "red-test"
MAX_ISSUES = 10
TOGETHER = "Red at night: many tests in one run"


def public(line, limit=300):
    """The failed line without what does not belong in public."""
    line = re.split(r"[;,]? *texts: \[", line)[0]       # ScreenReport: everything on the screen
    line = re.sub(r"\w+://\S+", "<address>", line)
    line = re.sub(r"[@!#$+][\w.=/+-]+:[\w.-]+(:\d+)?", "<id>", line)
    line = re.sub(r"[\w.+-]+@[\w-]+\.[\w.-]+", "<mail>", line)
    line = re.sub(r"\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b", "<address>", line)
    line = re.sub(r"\b[\w-]+(\.[\w-]+)*\.(local|lan|internal|ts\.net)\b", "<address>", line)
    line = re.sub(r"(?<![\w.])(/[\w.@+-]+){2,}", "<file>", line)
    line = re.sub(r"[`\x00-\x1f]", "'", line)
    return line if len(line) <= limit else line[:limit - 1] + "…"


def what(test):
    if test.killed:
        return f"{test.killed[0].upper()}{test.killed[1:]}" + (", green alone" if any(test.tries) else "")
    return "Green only on a later try" if any(test.tries) else "Red, also when it ran once more"


def entry(test, url):
    line = public(test.line) or "no failed line in the log"
    return f"{what(test)}: {url}\n\n```\n{line}\n```"


def body(test, url):
    return (f"{entry(test, url)}\n\n**Our agents look at this first:** the next free one "
            "takes it as AGENTS.md says, \"Issues and Beads\".\n\n"
            "First question: is the test wrong or the app? A test is repaired within 7 days or deleted "
            "(AGENTS.md, \"UI tests: at most 250\"). A fault in the app gets its own issue if it passes the "
            "three questions there. Close this one with the repair; a red night opens it again.\n\n"
            "Opened by the nightly run (`scripts/ci-red-tests.py`).")


def plan(tests, issues, url):
    """[(action, issue number or title, text)] for the tests of one run.

    issues: {title: {"number", "state", "texts"}}, every issue with the label."""
    red = {n: t for n, t in tests.items() if t.killed or t.how == "red"}
    steps = []

    def say(title, first, again, only_open=False):
        issue = issues.get(title)
        if issue is None:
            if not only_open:
                steps.append(("create", title, first))
        elif any(url in text for text in issue["texts"]):
            return      # the job ran twice
        elif issue["state"] == "OPEN":
            steps.append(("comment", issue["number"], again))
        elif not only_open:
            steps.append(("reopen", issue["number"], again))

    if len(red) > MAX_ISSUES:
        names = "\n".join(f"- `{n}`" for n in sorted(red))
        text = f"{len(red)} tests were red in one run, so look for one cause first: {url}\n\n{names}"
        say(TOGETHER, f"{text}\n\n**Our agents look at this first.**\n\n"
                      "Opened by the nightly run (`scripts/ci-red-tests.py`).", text)
        return steps
    for name in sorted(tests):
        test, title = tests[name], f"Red at night: {name}"
        if name in red:
            say(title, body(test, url), entry(test, url))
        elif test.how == "second":
            say(title, "", entry(test, url), only_open=True)
    return steps


def merge(logs):
    """One verdict per test; a test that ran in two jobs counts as its worse result."""
    worst = {}
    rank = lambda t: (bool(t.killed), ["first", "second", "red"].index(t.how))
    for log in logs:
        for name, test in testlog.read(log).items():
            if name not in worst or rank(test) > rank(worst[name]):
                worst[name] = test
    return worst


def main():
    dry = "--dry-run" in sys.argv[1:]
    repo, run = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_RUN_ID"]
    url = f"https://github.com/{repo}/actions/runs/{run}"
    jobs = testlog.gh("api", f"repos/{repo}/actions/runs/{run}/jobs?per_page=100", "--paginate", "--jq",
                      '.jobs[] | select((.name | startswith("Tests (")) and .status == "completed" and .conclusion != "skipped") | .id').split()
    tests = merge(testlog.job_log(repo, job) for job in jobs)
    found = json.loads(testlog.gh("issue", "list", "-R", repo, "--label", LABEL, "--state", "all", "--limit", "500",
                                  "--json", "number,title,state,body,comments"))
    issues = {}
    for i in sorted(found, key=lambda i: (i["state"] == "OPEN", i["number"])):     # an open one wins
        issues[i["title"]] = {"number": i["number"], "state": i["state"],
                              "texts": [i["body"]] + [c["body"] for c in i["comments"]]}
    steps = plan(tests, issues, url)
    print(f"{len(tests)} tests in {len(jobs)} jobs, {len(steps)} things to say.")
    if any(s[0] == "create" for s in steps) and not dry:
        testlog.gh("label", "create", LABEL, "-R", repo, "--force", "--color", "B60205",
                   "--description", "A test was red in the nightly run")
    for action, target, text in steps:
        print(f"{action} {target}" + (f"\n{text}\n" if dry else ""))
        if dry:
            continue
        if action == "create":
            print(testlog.gh("issue", "create", "-R", repo, "--title", target, "--label", f"{LABEL},needs-triage", "--body", text).strip())
            continue
        if action == "reopen":
            testlog.gh("issue", "reopen", str(target), "-R", repo)
        testlog.gh("issue", "comment", str(target), "-R", repo, "--body", text)


if __name__ == "__main__":
    main()
