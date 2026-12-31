# AGENTS.md

Rules for agents changing this repository. [README.md](README.md) explains the app; this file
says how to work on it.

## This repository is public

Everything here, issues and pull requests included, is visible to anyone. An issue or a pull
request carries no names of members or testers, no Matrix user or room IDs, no mail addresses,
no internal hostnames, no screenshots of real chats and no secrets. Describe the behaviour, not
the person who reported it. The report itself stays in the private hub repository.

## The app's concept

**What the app and the web chat are and should be is one page in the private hub repository**,
`docs/chat-konzept.md`, checked out at `~/localprojects/iphoneblog/docs/chat-konzept.md`. Read it
before you change how the app behaves or looks. If your change alters what it says, a pull request
for that page is part of the task, merged only after Thorsten's explicit yes. The rule in full is
in the hub's `AGENTS.md`.

## Simulators

A session boots an iOS simulator only through `scripts/build.sh` (`test`, `ui`, `integration`),
`scripts/perf.sh` or `scripts/store-screenshots.sh`, never with `xcrun simctl boot` by hand.
They take a simulator slot first and give it back, with the simulator shut down, when they end:
on the Mac Studio two slots for all local sessions together, one for CI, and a run that finds
none free waits ([docs/mac-runner.md](docs/mac-runner.md), "Simulator slots"). Device builds
take no slot.

## UI tests: at most 250

**Hard rule (Thorsten, 2026-12-30): `Tests/UITests` holds at most 250 tests. Whoever wants to add
one removes one first, in the same pull request.** Every `func test…` there counts once, however
many devices it runs on. Unit tests have no limit.

On the day of the rule there were 552. Until the count is down to 250, no pull request may raise
it, a package of several changes included:

```bash
git grep -hE 'func test[A-Z0-9][A-Za-z0-9_]*\(\)' -- Tests/UITests | wc -l
```

**A new UI test is allowed only for a core path or for a fault a person reported.** Everything
else gets a unit test, or none.

### Which UI tests stay

First three questions. One wrong answer and the test goes, whatever its score:

| Question | If not |
|---|---|
| Can only a UI test show this fault (touch, navigation, playback, system dialogs, app and server together)? | Write a unit test, delete the UI test |
| Is it the only UI test for this path? | Merge the two, or delete the weaker one |
| Is it green on the first try in at least 95 of 100 runs? | Repair it within 7 days or delete it |

Then the score. Higher is better; the lowest go first:

| KPI | How to measure | Points |
|---|---|---|
| **Reach** | Who takes this path? | every day 3, every week 2, rarely 1, only in a constructed case 0 |
| **Damage** | What if it breaks unnoticed? | lost message, wrong read state, sign-in, privacy, crash 3; a main function fails 2; a detour exists 1; looks only 0 |
| **Real faults found** | Faults in the app this test caught in the last 90 days, by issue. Faults in the test do not count | 2 each, at most 6 |
| **Steadiness** | Share of first tries that were green, from the CI logs | 98 % or more 0, below that -2 |
| **Time** | Median run time | up to 30 s 0, up to 60 s -1, longer -2 |

**Score = Reach x Damage + Real faults found + Steadiness + Time.** The core paths (#643) always
stay. A test with Reach 0 or Damage 0 and no real fault found goes first.

A pull request that adds a UI test names the test it removes and both scores. Look at the 20 lowest
scores before every release.

### Which UI tests can stop a release

Only the core paths, about 50. The others run at night. A red one of those is looked at the next
day and stops the submission to Apple only for a serious fault in the app.

## Which findings become work

Most new issues used to come from our own tests and from reading code, not from people. Each fix
then found the next small thing. These rules stop that.

**Open an issue only if at least one is true:**

1. A person noticed it: a member, a tester, Thorsten, App Review.
2. It can lose a message or a draft, show something as read that was not seen, sign someone out,
   crash the app, or show something to the wrong person.
3. A main function does not work under conditions members really have.

**Everything else goes on the later list:** one issue with the label `later`, closed as "not
planned", in three sentences: what happens, when, how it was found. It does not count as open work
and nobody works on it. It is opened again when a person reports it or when it turns out to be case
2 or 3. Search for it first; do not list the same thing twice.

### How we stop finding new ones without end

- **Fix what was reported, then stop.** Do not look for relatives of the fault, and do not test
  neighbouring cases that nobody reported. A second fault met on the way passes the three questions
  above or goes on the later list.
- **No bug hunts.** Reading code or driving the app to find faults happens only when Thorsten asks
  for it.
- **Test what members have.** A request made to fail at one exact moment, a server slowed down by
  seconds, hundreds of rooms or a busy Mac are not normal use. What shows only there is work only
  in case 2.
- **Name the cases before you build.** A feature starts with its main path and at most three ways
  it can fail. These get tests. More cases need a report from a person.
- **Three faults in one place mean the design is wrong.** After the third issue in the same area
  within two weeks (list position, read state, blocking), stop patching. Write down the one simple
  rule that would make all three impossible, and propose that change.
- **Prefer less code.** A fix that removes a special case beats one that adds a special case. If a
  small glitch needs a complicated fix, leave the glitch.
- **A red test is first a question about the test.** An unsteady test is repaired or deleted; it
  gets no issue of its own.
- **Proof in proportion.** P1 and P2: the test is shown red without the fix. Below that, one green
  test is enough: no red proof, no pictures, no extra device runs unless the layout differs there.
- **A release has a fixed content.** From the release candidate on, only case 2 goes in.
- **Measure it every week:** issues opened and closed, and how many of the new ones came from
  people. Healthy is: more closed than opened, and at least half from people. If not, the intake is
  too wide.

## Issues and Beads

Open work is GitHub issues. The rules for all five iPhoneblog repositories are one page in the
private hub repository `Philipp-solutions-de/iphoneblog`, `docs/issues.md`, checked out at
`~/localprojects/iphoneblog/docs/issues.md`. Read it before you open, take or close an issue. The
loop in short:

1. **Find:** `~/localprojects/iphoneblog/tools/issues ready ios` (the app's issues) or without
   `ios` (all repositories); `bd ready --json` for steps left by earlier sessions.
2. **Take:** `~/localprojects/iphoneblog/tools/issues start ios#<n>`, then
   `GITHUB_TOKEN=$(gh auth token) bd github pull <n>` and `bd update <bead> --claim`.
3. **Work** in beads under it (`bd create "<step>" --parent <bead> -t task`). Something a person
   should know, or that belongs to another repository, is a new GitHub issue instead.
4. **Finish:** the pull request says `Fixes #<n>` when the merge is the proof, `Refs #<n>`
   when the change must still reach the user; once the issue is closed,
   `GITHUB_TOKEN=$(gh auth token) bd github pull <n>` closes the bead. Stopping early:
   `tools/issues stop ios#<n>` and one comment with what is left.

**Keep the issue and the boards true** (boards
[iPhoneblog](https://github.com/orgs/Philipp-solutions-de/projects/1) and
[Chat](https://github.com/orgs/Philipp-solutions-de/projects/2)): Thorsten reads them, not the
sessions. Comment when something lands, move the Status, and close only with proof that the
change works where the user sees it.

**No feature freeze.** Thorsten lifted it on 2026-12-15 and decides when one starts again; until he
says so, features and bugs go in as usual.

This repository's beads: prefix `ios`. They are kept in `refs/dolt/data` on the private hub
repository, not here, so agents' notes stay private (`.beads/config.yaml`, `sync.remote`). The
database lives in the main checkout (`~/localprojects/iphoneblog-matrix-ios/.beads/`) and every
worktree uses it. If `bd` finds no database there, run `bd bootstrap` in the main checkout. Never
`bd github sync` or `bd github push` without `--issues` (they publish every local step), and
never `bd hooks install`.

## In the cloud

A cloud agent works on a rented Linux machine with a fresh clone. It has no Xcode and no simulator:
**it can write Swift here, but it cannot build or test the app.**

- **Never claim a build or a test.** Write in the pull request that nothing was built or run. The
  proof is the pull request's own checks, which run on a Mac. Read their result before you say that
  something works.
- **Green checks prove the build, the unit and sign-in tests, the smoke tests and the performance
  tests, nothing else.** On a smoke run "Tests (2/4)" to "(4/4)" are green without testing
  anything. Name what no check covered, and for a P1 or P2 fix that the test was not shown red
  without it. A skipped or cancelled check proves nothing.
- **Push once, when the change is done.** Every push takes Mac time; do not use CI to try things
  out.
- **The rules above count there too:** this repository is public (no names, no quotes from members),
  `Tests/UITests` may not grow, and only the findings named in "Which findings become work" become
  an issue. Leave opening and closing issues to a session on the Mac.
- **Change nothing under `.github/` or `scripts/mac-runner/` unless the brief says so.**
- **Work on a branch and open a pull request.** Never push to `main`, never set a tag, never start
  a release, a TestFlight upload or a workflow by hand. No secrets in prompts, scripts or
  environment variables. Never connect to the live chat server.
- **A cloud agent does not merge and never turns on auto-merge.** A merge to `main` uploads to
  TestFlight. A maintainer's session on a Mac checks the pull request first. Review comments from
  an agent are hints: check each one, fix what is right, answer what is not.
- **Not there:** `bd`, `tools/issues`, the boards and everything under `~/localprojects`. In
  Claude's cloud `gh pr` and `gh issue` are refused too; use REST:
  `gh api repos/Philipp-solutions-de/iphoneblog-matrix-ios/pulls` (or `/issues`, to read). Say in
  your last message what a session on the Mac must add.
- The rules for all repositories are in the private hub repository, `docs/cloud-agents.md`. They
  can be read only when the hub is attached to the session. **Without the hub, change how the app
  behaves or looks only as the brief says,** and say in the pull request that the concept page was
  not read.
