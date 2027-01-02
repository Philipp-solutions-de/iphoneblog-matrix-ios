"""What a finished test job's log says about each test, for first-try.py and ci-red-tests.py.

Read through `gh api …/logs`, after the job ended; no artifact, no recording. The log holds what
build.sh lets through: the results, the error lines, the tests over their time limit, and
red-alone.sh's verdict on a test that was killed without a result.
"""
import re
import subprocess

RESULT = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed)")
# build.sh names a test that Xcode stopped at its limit; only UI tests have one of their own.
OVER = re.compile(r"(?<![\w/.])(\w+)/(test\w+) ran past its time limit")
ABORTED = re.compile(r"(\w+)\.(\w+)/(test\w+): aborted, no result")
ERROR = re.compile(r"(?:([\w.+-]+\.swift:\d+)|<unknown>:0): error: -\[(\w+)\.(\w+) (\w+)\] : (.*)")


class Test:
    def __init__(self):
        self.tries = []     # True: passed. In the order of the log, red-alone.sh's own run last.
        self.killed = ""    # "stopped at its time limit" or "no result"
        self.line = ""      # the first failed line, as the log has it, without the folders

    @property
    def how(self):
        """"first", "second" (green, but not at the first try) or "red"."""
        if self.killed:
            return "second" if any(self.tries) else "red"
        return "first" if self.tries[0] else "second" if any(self.tries) else "red"


def read(log):
    """{"UITests.Class/test": Test}; a test that only skipped itself is not in it."""
    tests = {}
    for line in log.splitlines():
        if m := RESULT.search(line):
            tests.setdefault(f"{m[1]}.{m[2]}/{m[3]}", Test()).tries.append(m[4] == "passed")
        elif m := ERROR.search(line):
            test = tests.setdefault(f"{m[2]}.{m[3]}/{m[4]}", Test())
            test.line = test.line or (f"{m[1]}: " if m[1] else "") + m[5].strip()
        elif m := ABORTED.search(line):
            tests.setdefault(f"{m[1]}.{m[2]}/{m[3]}", Test()).killed = "no result"
        elif m := OVER.search(line):
            tests.setdefault(f"UITests.{m[1]}/{m[2]}", Test()).killed = "stopped at its time limit"
    return {name: t for name, t in tests.items() if t.tries or t.killed}


def gh(*args):
    return subprocess.run(["gh", *args], check=True, stdout=subprocess.PIPE).stdout.decode(errors="replace")


def job_log(repo, job):
    return gh("api", "--allow-escape-sequences", f"repos/{repo}/actions/jobs/{job}/logs")
