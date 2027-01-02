#!/usr/bin/env python3
"""Split the UI tests into shards of about equal time (docs/mac-runner.md, "Test shards").

    scripts/ui-shards.py ENUMERATED.json SHARDS SHARD [--preload SECONDS]
    scripts/ui-shards.py ENUMERATED.json --smoke LIST [SHARDS SHARD [--preload SECONDS]]
    scripts/ui-shards.py ENUMERATED.json --only NAMES [SHARDS SHARD [--preload SECONDS]]
    scripts/ui-shards.py --check-names SOURCES NAMES
    scripts/ui-shards.py --refresh UI_LOG...

--smoke prints the tests LIST names (scripts/smoke-tests.txt: one Class/test per line, # for
comments) and fails when one of them is not enumerated, so a renamed test cannot drop out of
the smoke run unseen. With SHARDS and SHARD it prints that shard's part of the list, split like the
full suite (the core gate on two Macs, core-gate.yml).

--only prints the tests NAMES asks for: classes or Class/test, separated by spaces or commas
(build.yml's choice "only"; with SHARDS and SHARD a release after a change to tests only,
ci-tests-only.py). --check-names checks the same text against the Swift files in
SOURCES (Tests/UITests) before anything is built and prints the names, one space between them.
Both fail on an empty text, on any other character and on a name that does not exist. The text
comes from whoever starts the run: an error message repeats it only once it is known to be clean.

--refresh rewrites scripts/ui-test-times.json from the ui.log of green CI runs (the artifact
"logs-n" of each shard): each test's mean time over the runs where it passed.

ENUMERATED.json is what `xcodebuild test-without-building -enumerate-tests
-test-enumeration-format json -test-enumeration-style flat` writes for the UITests xctestrun.
Prints the tests of shard SHARD (1-based), one `UITests/Class/test` per line, for
`-only-testing:`. Times come from scripts/ui-test-times.json (seconds per test, measured on
the Mac Studio); a test not in it counts as the median. --preload is time shard 1 spends on
other work first (the unit and sign-in tests). Every shard computes the same split, and the
script fails unless the shards together hold every enumerated test exactly once: nothing is
skipped, nothing runs twice.
"""
import json
import pathlib
import re
import statistics
import sys

TIMES = pathlib.Path(__file__).parent / "ui-test-times.json"


def refresh(logs):
    seen = {}
    for log in logs:
        text = pathlib.Path(log).read_text(errors="replace")
        for cls, test, secs in re.findall(r"-\[UITests\.(\w+) (\w+)\]' passed \(([\d.]+) seconds", text):
            seen.setdefault(f"{cls}/{test}", []).append(float(secs))
    if not seen:
        sys.exit("ui-shards: no passed tests in these logs")
    times = {t: round(statistics.mean(v), 1) for t, v in sorted(seen.items())}
    TIMES.write_text(json.dumps(times, indent=1) + "\n")
    print(f"ui-shards: {len(times)} tests, {sum(times.values()) / 60:.0f} min in all", file=sys.stderr)


def split(tests, times, shards, preload=0.0):
    known = [times[t] for t in tests if t in times]
    default = statistics.median(known) if known else 60.0
    load = [0.0] * shards
    load[0] = preload
    parts = [[] for _ in range(shards)]
    # Longest first, each to the shard with the least time so far; names break ties, so the
    # split is the same on every machine.
    for t in sorted(tests, key=lambda t: (-times.get(t, default), t)):
        i = min(range(shards), key=lambda i: (load[i], i))
        parts[i].append(t)
        load[i] += times.get(t, default)
    return parts, load


def enumerated_tests(path):
    data = json.loads(pathlib.Path(path).read_text())
    if data.get("errors"):
        sys.exit(f"ui-shards: enumeration reported errors: {data['errors']}")
    tests = []
    for value in data["values"]:
        for entry in value["enabledTests"]:
            ident = entry["identifier"].removesuffix("()")
            if not ident.startswith("UITests/"):
                sys.exit(f"ui-shards: unexpected test {ident}")
            tests.append(ident.removeprefix("UITests/"))
    if not tests:
        sys.exit("ui-shards: no tests enumerated")
    return tests


def smoke(enumerated, listing, shards=1, shard=1, preload=0.0):
    tests = set(enumerated_tests(enumerated))
    wanted = [line.strip() for line in pathlib.Path(listing).read_text().splitlines()]
    wanted = [t for t in wanted if t and not t.startswith("#")]
    missing = [t for t in wanted if t not in tests]
    if missing:
        sys.exit(f"ui-shards: {listing} names tests that do not exist: {', '.join(missing)}")
    if len(set(wanted)) != len(wanted):
        sys.exit(f"ui-shards: {listing} names a test twice")
    times = json.loads(TIMES.read_text())
    secs = sum(times.get(t, 60.0) for t in wanted)
    print(f"smoke: {len(wanted)} of {len(tests)} UI tests, about {secs / 60:.0f} min", file=sys.stderr)
    for t in part(wanted, shards, shard, preload):
        print(f"UITests/{t}")


def part(wanted, shards, shard, preload):
    """That shard's part of a list, split like the full suite; the whole list with one shard."""
    if not 1 <= shard <= shards:
        sys.exit(f"ui-shards: no shard {shard} of {shards}")
    if shards == 1:
        return wanted
    parts, load = split(wanted, json.loads(TIMES.read_text()), shards, preload)
    if sorted(t for p in parts for t in p) != sorted(wanted) or not parts[shard - 1]:
        sys.exit("ui-shards: the shards do not hold every test of the list exactly once")
    print(f"shard {shard}/{shards}: {len(parts[shard - 1])} tests, about {load[shard - 1] / 60:.0f} min", file=sys.stderr)
    return parts[shard - 1]


def tests_in(text):
    """The tests in a Swift file: test…() without arguments, by class."""
    tests, cls = [], None
    for line in text.splitlines():
        if m := re.match(r"(?:@\w+ )*(?:\w+ )*?(?:class|extension) (\w+)", line):
            cls = m[1]
        elif cls and (m := re.match(r"\s+(?:@\w+ )*(?:\w+ )*?func (test\w*)\(\)", line)):
            tests.append(f"{cls}/{m[1]}")
    return tests


def source_tests(folder):
    """The tests in the Swift files, before a build exists."""
    tests = [t for file in sorted(pathlib.Path(folder).glob("**/*.swift")) for t in tests_in(file.read_text())]
    if not tests:
        sys.exit(f"ui-shards: no UI tests in {folder}")
    return tests


def named(tests, text):
    """The names in the text, and the tests they stand for, each once, in the order asked for."""
    odd = sorted(set(re.sub(r"[A-Za-z0-9_/, ]", "", text)))
    if odd:
        sys.exit("ui-shards: only letters, digits, _ / comma and space are allowed in the names; "
                 f"found {ascii(''.join(odd[:10]))}")
    names = list(dict.fromkeys(re.split(r"[ ,]+", text.strip(" ,"))))
    if names == [""]:
        sys.exit("ui-shards: no names; give test classes or Class/test, separated by spaces or commas")
    chosen = {n: [t for t in tests if t == n or t.split("/")[0] == n] for n in names}
    unknown = [n for n, found in chosen.items() if not found]
    if unknown:
        sys.exit(f"ui-shards: no such UI test: {', '.join(unknown)}")
    return names, list(dict.fromkeys(t for found in chosen.values() for t in found))


def report_named(tests, everything):
    times = json.loads(TIMES.read_text())
    secs = sum(times.get(t, 60.0) for t in tests)
    print(f"only: {len(tests)} of {len(everything)} UI tests, about {secs / 60:.0f} min", file=sys.stderr)


def main():
    args = sys.argv[1:]
    if len(args) == 3 and args[0] == "--check-names":
        everything = source_tests(args[1])
        names, tests = named(everything, args[2])
        report_named(tests, everything)
        return print(" ".join(names))
    if args[:1] == ["--refresh"]:
        return refresh(args[1:])
    preload = 0.0
    if "--preload" in args:
        i = args.index("--preload")
        preload = float(args[i + 1])
        del args[i:i + 2]
    if len(args) in (3, 5) and args[1] == "--smoke":
        return smoke(args[0], args[2], *map(int, args[3:]), preload=preload)
    if len(args) in (3, 5) and args[1] == "--only":
        everything = enumerated_tests(args[0])
        _, tests = named(everything, args[2])
        report_named(tests, everything)
        tests = part(tests, *(map(int, args[3:]) if args[3:] else (1, 1)), preload)
        return print("\n".join(f"UITests/{t}" for t in tests))
    if len(args) != 3:
        sys.exit(__doc__)
    enumerated, shards, shard = args[0], int(args[1]), int(args[2])
    tests = enumerated_tests(enumerated)
    times = json.loads(TIMES.read_text())
    parts, load = split(tests, times, shards, preload)

    flat = [t for p in parts for t in p]
    if sorted(flat) != sorted(tests) or len(set(flat)) != len(flat):
        sys.exit("ui-shards: the shards do not hold every test exactly once")
    for i, (p, l) in enumerate(zip(parts, load), 1):
        print(f"shard {i}/{shards}: {len(p)} tests, about {l / 60:.0f} min", file=sys.stderr)
    for t in parts[shard - 1]:
        print(f"UITests/{t}")


if __name__ == "__main__":
    main()
