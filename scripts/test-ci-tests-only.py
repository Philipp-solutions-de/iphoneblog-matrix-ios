#!/usr/bin/env python3
"""Tests for ci-tests-only.py: a small repository of its own, made-up runs and logs. Every rule has
a case that holds and one that breaks it. Runs in the job "Pick a runner", and by hand."""
import json
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SCRIPT = HERE / os.environ.get("SCRIPT", "ci-tests-only.py")      # SCRIPT: a broken copy, to see this file turn red
REPO, XCODE = "owner/app", "27.3 (27C47)"
NOW = "2027-01-02T12:00:00+00:00"
fails = 0


def swift(name, *tests, base="XCTestCase", body=""):
    return f"import XCTest\n\n/// About {name}.\nfinal class {name}: {base} {{\n" + \
        "".join(f"    func {t}() throws {{\n        {body}\n    }}\n\n" for t in tests) + "}\n"


FILES = {
    "App/Main.swift": "let app = 1\n", "project.yml": "a: 1\n", "scripts/build.sh": "true\n", "Tests/AppTests/UnitTests.swift": "// 1\n",
    "Tests/UITests/AUITests.swift": swift("AUITests", "testOne", "testTwo"),
    "Tests/UITests/BUITests.swift": swift("BUITests", "testOne", body="few()"),
    "Tests/UITests/CoreUITests.swift": swift("CoreUITests", "testCore", "testOther"),
    "Tests/UITests/Few.swift": "import XCTest\n\nextension XCTestCase {\n    /// Helps.\n    func few() {\n        let many = 1\n    }\n    private func hidden() {}\n}\n",
    "Tests/UITests/Many.swift": "struct Many {\n    var x = 1\n}\n",
    "Tests/UITests/Middle.swift": "enum Middle {\n    static let value = Deep.value\n}\n",
    "Tests/UITests/Deep.swift": "enum Deep {\n    static let value = 1\n}\n",
    "Tests/UITests/DUITests.swift": swift("DUITests", "testOne", body="_ = Middle.value"),
    "Tests/UITests/BaseCase.swift": "import XCTest\n\nclass BaseCase: XCTestCase {\n    func open() {}\n}\n",
    "Tests/UITests/EUITests.swift": swift("EUITests", "testOne", base="BaseCase"),
    "Tests/UITests/PadUITests.swift": swift("PadUITests", "testPad"),
    **{f"Tests/UITests/M{n}UITests.swift": swift(f"M{n}UITests", "testOne", body="_ = Many()") for n in range(6)},
}
ALL = ["AUITests testOne", "AUITests testTwo", "BUITests testOne", "CoreUITests testCore", "CoreUITests testOther",
       "DUITests testOne", "EUITests testOne", *[f"M{n}UITests testOne" for n in range(6)]]

tmp = tempfile.TemporaryDirectory()
root = pathlib.Path(tmp.name, "repo")
git_env = {"PATH": os.environ["PATH"], "HOME": tmp.name, "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.com",
           "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.com"}


def git(*args):
    return subprocess.run(["git", *args], cwd=root, env=git_env, check=True, capture_output=True, text=True).stdout.strip()


def commit(changes, parent=None):
    if parent:
        git("checkout", "-q", "-f", parent)
    for path, text in changes.items():
        file = root / path
        if text is None:
            file.unlink()
        else:
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text)
    git("add", "-A")
    git("commit", "-q", "--allow-empty", "-m", "x")
    return git("rev-parse", "HEAD")


def run(number, sha, **other):
    return {"id": number, "head_sha": sha, "head_branch": "v1.0.0-rc1", "event": "push", "created_at": "2027-01-01T12:00:00Z",
            "html_url": f"https://example.com/runs/{number}", "head_repository": {"full_name": REPO}, **other}


def jobs(number, ui=("success",) * 4, build="success"):
    def job(n, name, conclusion, step):
        return {"id": number * 10 + n, "name": name, "conclusion": conclusion, "run_attempt": 1, "started_at": "2027-01-01T12:10:00Z",
                "steps": [{"name": step, "conclusion": conclusion}]}
    listed = [job(0, "Build", build, "Build")] + [job(n, f"Tests ({n}/4)", c, "UI tests" if c else "Not needed") for n, c in enumerate(ui, 1)]
    return {"total_count": len(listed), "jobs": listed}


def lines(results):
    return "".join(f"2027-01-01T12:30:00.0000000Z {line}\n" for line in results)


def result(test, *words):
    return [f"Test Case '-[UITests.{test}]' {w} (1.000 seconds)." for w in words]


GREEN = {**{t: result(t, "passed") for t in ALL}, "PadUITests testPad": result("PadUITests testPad", "skipped")}


def case(what, want, head, earlier, results=None, event="push", ref="refs/tags/v1.0.0-rc2", xcode=XCODE, here=XCODE, job=None, spoil=None):
    """want: None (everything runs) or the exact set of names; a list adds words the reason must hold."""
    global fails
    want, *words = want if isinstance(want, list) else [want]
    with tempfile.TemporaryDirectory() as folder:
        api = pathlib.Path(folder)
        (api / "runs.json").write_text(json.dumps({"workflow_runs": earlier}))
        (api / "core.txt").write_text("# the core paths\nCoreUITests/testCore\n")
        for r in earlier:
            log = {**GREEN, **((results or {}).get(r["id"], {}) if isinstance(results, dict) else {})}
            version, number = xcode.rstrip(")").split(" (")
            (api / f"jobs-{r['id']}.json").write_text(json.dumps(job(r["id"]) if job else jobs(r["id"])))
            (api / f"log-{r['id'] * 10}.txt").write_text(lines([f"Xcode {version}", f"Build version {number}"]))
            tests = [l for t in log.values() for l in t]
            for n in range(1, 5):
                (api / f"log-{r['id'] * 10 + n}.txt").write_text(lines(tests if n == 2 else []))
        if spoil:
            spoil(api)
        done = subprocess.run([SCRIPT], cwd=root, capture_output=True, text=True, env={
            **git_env, "API_DIR": folder, "CORE_PATHS": str(api / "core.txt"), "NOW": NOW, "HEAD_COMMIT": head, "GITHUB_RUN_ID": "99",
            "GITHUB_REPOSITORY": REPO, "EVENT_NAME": event, "REF": ref, "BUILD_XCODE": here})
    out = dict(l.split("=", 1) for l in done.stdout.splitlines())
    names = set(out["names"].split()) if out.get("tests") == "changed" else None
    lacks = [w for w in words if w not in done.stderr]
    if done.returncode == 0 and names == want and not lacks and (want is not None or not done.stdout):
        print(f"ok   {what}")
    else:
        fails += 1
        print(f"FAIL {what}: want {want} {words}, got {names}, exit {done.returncode}\n{done.stderr}")


root.mkdir()
git("init", "-q")
base = commit(FILES)
A = "Tests/UITests/AUITests.swift"
CORE, PAD = "CoreUITests/testCore", "PadUITests/testPad"
short = {"AUITests", CORE, PAD}
new_a = commit({A: FILES[A] + "// new\n"}, base)
first = [run(1, base)]

# What may run short, and what the summary says
case("one test file changed: its class, the core paths and what was skipped", [short, "[run 1](https://example.com/runs/1)", "v1.0.0-rc1", base[:8],
     "only test code changed (1 file(s))", "Tests/UITests/AUITests.swift", "4 of 14 UI tests", "the other 10 UI tests"], new_a, first)
case("a unit test changed: the core paths, no class", {CORE, PAD}, commit({"Tests/AppTests/UnitTests.swift": "// 2\n"}, base), first)
case("a new test class", {"NewUITests", CORE, PAD}, commit({"Tests/UITests/NewUITests.swift": swift("NewUITests", "testNew")}, base), first)
case("a test file deleted", {CORE, PAD}, commit({A: None}, base), first)
case("the nightly run of main counts", short, new_a, [run(1, base, event="workflow_dispatch", head_branch="main")])

# Files that are not tests
for path, what in [("App/Main.swift", "the app"), ("scripts/build.sh", "a script"), ("project.yml", "the packages"), ("Package.resolved", "a new package file"),
                   ("Tests/UITests/Fixtures/page.json", "a fixture"), ("Tests/Other/Shared.swift", "another folder under Tests"), ("README.md", "a page")]:
    case(f"{what} changed too: everything", [None, "not test code"], commit({A: FILES[A] + "// new\n", path: "b: 2\n"}, base), first)
case("an app file moved among the tests: everything", [None, "not test code"],
     commit({"App/Main.swift": None, "Tests/UITests/Main.swift": FILES["App/Main.swift"]}, base), first)
case("nothing changed: everything", [None, "nothing changed"], base, first)

# Helper files
case("a helper that one class uses", {"BUITests", CORE, PAD}, commit({"Tests/UITests/Few.swift": FILES["Tests/UITests/Few.swift"].replace("= 1", "= 2")}, base), first)
case("a helper behind a helper", {"DUITests", CORE, PAD}, commit({"Tests/UITests/Deep.swift": FILES["Tests/UITests/Deep.swift"].replace("= 1", "= 2")}, base), first)
case("the class others inherit from", {"EUITests", CORE, PAD}, commit({"Tests/UITests/BaseCase.swift": FILES["Tests/UITests/BaseCase.swift"].replace("{}", "{ }")}, base), first)
case("a helper that six classes use: everything", [None, "6 further test classes"], commit({"Tests/UITests/Many.swift": "struct Many {\n    var x = 2\n}\n"}, base), first)
case("a helper that five classes use", {*[f"M{n}UITests" for n in range(6)], CORE, PAD},
     commit({"Tests/UITests/Many.swift": "struct Many {\n    var x = 2\n}\n", "Tests/UITests/M5UITests.swift": FILES["Tests/UITests/M5UITests.swift"] + "// new\n"}, base), first)
for text, what in [("extension Many: CustomStringConvertible {\n    var description: String { \"\" }\n}\n", "a conformance"),
                   ("extension Array {\n    subscript(safe i: Int) -> Int { i }\n}\n", "a subscript"), ("infix operator ~~\n", "an operator")]:
    case(f"{what} in a helper: everything", None, commit({"Tests/UITests/New.swift": text}, base), first)

# What the earlier run proved
bad = lambda test, *words: {1: {test: result(test, *words)}}
case("red there, and changed since: the case this is for", short, new_a, first, bad("AUITests testOne", "failed", "failed"))
case("red there, and not changed: everything", [None, "BUITests/testOne"], new_a, first, bad("BUITests testOne", "failed", "failed"))
case("green at the second try there", short, new_a, first, bad("BUITests testOne", "failed", "passed"))
case("green only alone there: everything", [None, "not green there"], new_a, first, bad("BUITests testOne", "failed", "failed", "passed"))
case("stopped at its time limit there: everything", [None, "not green there"], new_a, first,
     {1: {"BUITests testOne": ["build.sh: BUITests/testOne ran past its time limit", *result("BUITests testOne", "passed")]}})
case("killed without a result there, then green alone: everything", [None, "not green there"], new_a, first,
     {1: {"BUITests testOne": ["UITests.BUITests/testOne: aborted, no result (green alone)", *result("BUITests testOne", "passed")]}})
case("no result there: everything", [None, "no result there"], new_a, first, {1: {"BUITests testOne": []}})
case("a part that never ran its UI tests: everything", [None, "not a full run"], new_a, first, job=lambda n: jobs(n, ("success", "success", "success", "")))
case("a part that was cancelled: everything", [None, "not a full run"], new_a, first, job=lambda n: jobs(n, ("success", "cancelled", "success", "success")))
case("a red part whose red test changed", short, new_a, first, bad("AUITests testOne", "failed", "failed"), job=lambda n: jobs(n, ("success", "failure", "success", "success")))
case("its build was red: everything", [None, "build was not green"], new_a, first, job=lambda n: jobs(n, build="failure"))
case("another Xcode there: everything", [None, "built with Xcode 27.2"], new_a, first, xcode="27.2 (27B1)")
case("this build's Xcode unknown: everything", None, new_a, first, here="")

# Which earlier run
case("no earlier run: everything", [None, "no full run"], new_a, [])
case("one too old: everything", [None, "no full run"], new_a, [run(1, base, created_at="2026-12-25T12:00:00Z")])
case("a pull request's: everything", [None, "no full run"], new_a, [run(1, base, event="pull_request")])
case("a hand run on a branch: everything", [None, "no full run"], new_a, [run(1, base, event="workflow_dispatch", head_branch="ai/x")])
case("another repository's: everything", [None, "no full run"], new_a, [run(1, base, head_repository={"full_name": "other/app"})])
case("only this run itself: everything", [None, "no full run"], new_a, [run(99, base)])
newer = commit({A: FILES[A] + "// newer\n", "Tests/UITests/BUITests.swift": FILES["Tests/UITests/BUITests.swift"] + "// newer\n"}, new_a)
case("a short run is no proof, the full one before it is", [{"AUITests", "BUITests", CORE, PAD}, "runs/1"], newer,
     [run(2, new_a, created_at="2027-01-01T18:00:00Z"), run(1, base)], {2: {t: [] for t in ALL if t[0] not in "AC"}})

# No usable answer
case("the list of runs is no JSON: everything", [None, "no usable answer"], new_a, first, spoil=lambda d: (d / "runs.json").write_text("<html>"))
case("a log is gone: everything", [None, "not readable"], new_a, first, spoil=lambda d: (d / "log-12.txt").unlink())
case("the earlier commit cannot be had: everything", [None, "not readable"], new_a, [run(1, "0123456789" * 4)])
case("a core path that does not exist: everything", [None, "does not exist"], new_a, first, spoil=lambda d: (d / "core.txt").write_text("GoneUITests/testGone\n"))

# Only a release tag
for event, ref in [("push", "refs/heads/main"), ("pull_request", "refs/pull/1/merge"), ("workflow_dispatch", "refs/tags/v1.0.0"), ("push", "refs/heads/v1")]:
    case(f"{event} of {ref}: as always", [None, "no release run"], new_a, first, event=event, ref=ref)

# How build.yml uses it: a missing answer, whatever the cause, is the full suite.
build = (HERE.parent / ".github/workflows/build.yml").read_text()
step = build.split("      - name: Only tests changed since a green run?\n")[-1].split("      - name: ")[0]
for what, holds in [
        ("a failed step falls back to the full suite", "continue-on-error: true" in step and "timeout-minutes:" in step),
        ("only a release tag, only on our Macs", "github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v') && needs.pick.outputs.where == 'mac'" in step),
        ("no answer leaves the pick's tests, names, parts and number", all(
            f"{key}: ${{{{ steps.changed.outputs.{out} || needs.pick.outputs.{out} }}}}" in build
            for key, out in [("tests", "tests"), ("names", "names"), ("of", "of"), ("SHARDS", "shards")])),
        ("the reason reaches the summary", 'cat reason.txt | tee -a "$GITHUB_STEP_SUMMARY"' in step),
        ("the upload still needs the tests", "needs: [pick, build, test]\n    if: vars.TESTFLIGHT_ENABLED == 'true' && startsWith(github.ref, 'refs/tags/v')" in build)]:
    print(f"{'ok  ' if holds else 'FAIL'} build.yml: {what}")
    fails += not holds

print("all passed" if not fails else f"{fails} failed")
sys.exit(bool(fails))
