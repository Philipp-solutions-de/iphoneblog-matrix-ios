#!/usr/bin/env python3
"""How often is each UI test green at its first try? (#638, AGENTS.md "Which UI tests stay": at
least 95 of 100 runs, else repair it within 7 days or delete it.)

    scripts/first-try.py [--days 16] [--below 95] [--all] [--cache build/first-try]

Reads, through `gh api`, the logs of finished test jobs of build.yml: no artifacts, no recordings.
A job's log never changes, so each is fetched once and kept in the cache folder. Prints a Markdown
table of the tests below the limit, for the tests this checkout has (--all: every one).

Three groups, never added up:
- **main**: pushes (the smoke tests), the nightly and hand runs on main, and release tags (the full
  suite), on our Macs. The share counts these only.
- **named**: runs of named tests on branches. Some of them are red on purpose, a fault shown before
  its fix, so they are a hint and no measure.
- **GitHub's Mac**: named and weekly runs there. That Mac is about six times slower per test.

A try is xcodebuild's own: green at the first try, green only at the second (its retry or
red-alone.sh), or red. A try without a result (a crash, the time limit) is not green; a test that
skips itself does not count, nor one that was cut off with its job. A red may also have been a real fault in the app at that time: the log
cannot tell, so the table says when the last red was.

"Enough runs to say so?" is yes when a test that is green in exactly LIMIT % of its runs would do
this badly in fewer than 1 of 20 series. Among 250 tests chance alone can give a few such rows, so
look at the date too. The other way round, 59 green runs in a row are needed to say "at least 95 %".
"""
import argparse
import concurrent.futures
import datetime
import json
import math
import os
import re
import subprocess
import sys

import testlog

REPO = os.environ.get("GITHUB_REPOSITORY", "Philipp-solutions-de/iphoneblog-matrix-ios")
GROUPS = ("main", "named", "hosted")


def group_of(run, job):
    """The group a job counts in, or None."""
    if "xcode-27" in (job.get("labels") or []):
        hosted = run["head_branch"] == "main" or run["display_title"].startswith("Named UI tests")
        return "hosted" if hosted else None
    if run["display_title"].startswith("Named UI tests"):
        return "named"
    return "main" if on_main(run) else None


def on_main(run):
    tag = run["event"] == "push" and re.match(r"v\d", run["head_branch"])
    return bool(tag) or (run["head_branch"] == "main" and run["event"] != "pull_request")


def ran_ui_tests(job):
    return job["status"] == "completed" and any(
        s["name"] == "UI tests" and s.get("conclusion") in ("success", "failure", "cancelled")
        for s in job.get("steps") or [])


def chance(runs, green, share):
    """How likely a test with this share is green at most `green` times in `runs` runs."""
    return sum(math.comb(runs, k) * share**k * (1 - share)**(runs - k) for k in range(green + 1))


def add_up(results):
    """[(date, group, {test: how})] -> {test: {group: [runs, first, second, last red]}}"""
    tests = {}
    for date, group, found in sorted(results, key=lambda r: r[0]):
        for test, how in found.items():
            row = tests.setdefault(test, {g: [0, 0, 0, ""] for g in GROUPS})[group]
            row[0] += 1
            row[1] += how == "first"
            row[2] += how == "second"
            if how != "first":
                row[3] = date[:10]
    return tests


def table(tests, limit):
    """The Markdown report."""
    share = limit / 100
    low = [(t, g) for t, g in tests.items() if g["main"][0] and g["main"][1] / g["main"][0] < share]
    low.sort(key=lambda r: (r[1]["main"][1] / r[1]["main"][0], -r[1]["main"][0], r[0]))
    out = [f"| Test | Runs on main | Green at the first try | Only at the second | Red | Last red | Enough runs to say so? | Named runs, green at the first try | GitHub's Mac |",
           "|---|---|---|---|---|---|---|---|---|"]
    pair = lambda row: f"{row[1]} of {row[0]}" if row[0] else "none"
    for test, g in low:
        runs, first, second, last = g["main"]
        sure = "yes" if chance(runs, first, share) < 0.05 else "no"
        out.append(f"| `{test}` | {runs} | {first} ({100 * first / runs:.1f} %) | {second} | {runs - first - second} | {last} | {sure} | {pair(g['named'])} | {pair(g['hosted'])} |")
    counts = sorted(g["main"][0] for g in tests.values())
    enough = math.ceil(math.log(0.05) / math.log(share))
    proven = sum(1 for g in tests.values() if g["main"][0] >= enough and g["main"][0] == g["main"][1])
    other = sum(1 for g in tests.values() if not g["main"][0] and any(g[k][0] > g[k][1] for k in ("named", "hosted")))
    never = sum(1 for n in counts if n == 0)
    out += ["", f"{len(tests)} tests, {len(low)} below {limit} %. Runs on main per test: "
            + (f"{counts[0]} to {counts[-1]}, median {counts[len(counts) // 2]}." if counts else "none."),
            f"At least {limit} % is shown only by {enough} green runs without a red one: {proven} tests have that."]
    if never:
        out.append(f"{never} tests have no run on main yet, {other} of them with a red first try elsewhere.")
    return "\n".join(out)


def ours():
    """The UI tests of this checkout, as Class/test."""
    found, name = set(), None
    for path in subprocess.run(["git", "ls-files", "Tests/UITests/*.swift"], check=True, stdout=subprocess.PIPE, text=True).stdout.split():
        for line in open(path, errors="replace"):
            m = re.search(r"\b(?:class|extension) (\w+)", line)
            if m and not line.lstrip().startswith("//"):
                name = m[1]
            m = re.match(r"\s*(?:\w+ )*func (test[A-Z0-9]\w*)\(\)", line)
            if m and name:
                found.add(f"{name}/{m[1]}")
    return found


def collect(days, cache):
    os.makedirs(cache, exist_ok=True)
    since = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)).strftime("%Y-%m-%d")
    wanted = '.workflow_runs[] | select(.status == "completed") | {id, created_at, event, head_branch, display_title}'
    runs = []
    # Three searches: one answers at most 1,000 runs, and pull requests are most of them.
    for query in ("branch=main", "event=workflow_dispatch", "event=push"):
        text = testlog.gh("api", f"repos/{REPO}/actions/workflows/build.yml/runs?per_page=100&created=>={since}&{query}", "--paginate", "--jq", wanted)
        runs += [json.loads(l) for l in text.splitlines() if l]
    runs = [r for r in {r["id"]: r for r in runs}.values()
            if on_main(r) or r["display_title"].startswith("Named UI tests")]

    def jobs(run):
        # filter=all: a job that was started again keeps its first attempt, which counts too.
        text = testlog.gh("api", f"repos/{REPO}/actions/runs/{run['id']}/jobs?per_page=100&filter=all", "--paginate", "--jq",
                          ".jobs[] | {id, status, labels, steps: [.steps[]? | {name, conclusion}]}")
        found = [json.loads(l) for l in text.splitlines() if l]
        return [(run, j["id"], group_of(run, j)) for j in found if ran_ui_tests(j) and group_of(run, j)]

    def results_of(entry):
        run, job, group = entry
        kept = os.path.join(cache, f"{job}.json")
        if not os.path.exists(kept):
            try:
                log = testlog.job_log(REPO, job)
            except subprocess.CalledProcessError:
                return None         # GitHub deletes logs after a while
            found = {name.removeprefix("UITests."): t.how for name, t in testlog.read(log).items() if name.startswith("UITests.")}
            with open(kept + ".part", "w") as f:
                json.dump(found, f)
            os.replace(kept + ".part", kept)
        with open(kept) as f:
            return run["id"], (run["created_at"], group, json.load(f))

    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        entries = [e for es in pool.map(jobs, runs) for e in es]
        read = [r for r in pool.map(results_of, entries) if r]
    return [r for _, r in read], since, len({i for i, _ in read}), len(entries) - len(read)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--days", type=int, default=16)
    p.add_argument("--below", type=int, default=95)
    p.add_argument("--all", action="store_true")
    p.add_argument("--cache", default="build/first-try")
    a = p.parse_args()
    results, since, runs, gone = collect(a.days, a.cache)
    tests = add_up(results)
    if not a.all:
        here = ours()
        tests = {t: tests.get(t, {g: [0, 0, 0, ""] for g in GROUPS}) for t in here}
    print(f"UI tests at their first try since {since}: {runs} runs, {len(results)} jobs.\n")
    print(table(tests, a.below))
    if gone:
        print(f"{gone} jobs left no log to read.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"first-try: gh failed: {error}")
